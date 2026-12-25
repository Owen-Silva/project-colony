extends PanelContainer
## Build mode's docked building picker (lane buildmode, 2026-12-06; DESIGN "Build mode"). A parchment column on the
## left edge of the screen while Build mode (key 1) is on: every building of the catalog (Contract.catalog_all(),
## the same list as the full picker on E) grouped by category, each row = icon, name and cost. A click on a row puts
## that building in the hand (picked(id) -> main.set_hand); the row of the building in hand is framed. Locked rows
## (tech not researched) are dimmed, their cost line says "Research X first", and they can't be picked.
## Rows the colony can't pay for right now (colony stock short of the cost) are dimmed with the cost in the missing
## colour (ColonyHud.WARN); they can still be picked and placed, like on E's picker: the site waits for materials.
## Names and costs never clip: a line longer than the text column wraps (wrap_art), so every row shows its full cost
## at any ui scale (the column is in art px).
## Lock states are recomputed on refresh() when the researched count changes, never per frame.
## Citizens (lane cit-ui, a world with sim.colony.cit; lane pub-priv: the own_marks.gd chips): a key under the title
## (the brass Public chip: everything the player places; the crest Family chip: the kinds families build themselves),
## and rows of those kinds (UiApi.kind_role "private" or "dual") get the crest chip and "Families" under their cost
## (they stay pickable: placed by the player they are public works); every tooltip says who builds the kind. The key
## and chips are made the first time citizens are on (never with citizens off) and shown / hidden only when the on/off
## state of the refreshed sim changes (a cached bool).
## Never writes the sim. Sized and placed by game/build_mode.gd (_layout): below the planet card, above the menu bar.

signal picked(id: String)

const NoColony = preload("res://ui/no_colony.gd")   # lane space2: the one line for a player with no colony
const Defs = preload("res://sim/defs.gd")
const Contract = preload("res://ui/contract.gd")
const GameTheme = preload("res://ui/game_theme.gd")
const PixelFont = preload("res://ui/theme/pixel_font.gd")
const Inventory = preload("res://ui/inventory.gd")   # its static icon() (the same building icons as the picker)
const ColonyHud = preload("res://ui/colony_hud.gd")  # its WARN: the HUD's missing / short colour on parchment
const OwnMarks = preload("res://game/art/own_marks.gd")   # lane pub-priv: the Public / Family chips, words, colours
const UiApi = preload("res://sim/citizens/ui_api.gd")
const Charter = preload("res://sim/charter.gd")   # lane th-text: the Town Hall's text in a citizens world
const WholeRows = preload("res://ui/whole_rows.gd")
const Levels = preload("res://sim/levels.gd")    # v0.2.4 LV-D: the level picker's families

const HEADING := Color("#5e3424")    # the picker's category heading colour (dark brown on the parchment)
const LOCK_TEXT := Color("#8c2438")  # "Research X first" (palette CLOTH_RED[1])
const COST_TEXT := Color("#4a3b2c")
const LOCKED_TINT := Color(0.78, 0.72, 0.7, 0.55)
const SHORT_TINT := Color(1, 1, 1, 0.72)   # a row the colony can't pay for yet (the cost line turns WARN red)
const KEY_PUBLIC := "Public: everything you place"     # lane pub-priv: the key's two lines (own_marks words first)
const KEY_FAMILY := "Family: families build these for themselves"
const TEXT_W_MIN := 84               # art px for the name / cost column (longer names / costs wrap: wrap_art)
const TEXT_W_MAX := 124
const ICON := 16                     # art px
const SCROLL_GAP := 3                # look-lk5 #8: art px between the cards' right frame and the scroll bar

var hand := ""                       # the building in hand (its row is framed)
var rows := {}                       # id -> row (PanelContainer)
var scroll: ScrollContainer
var _clock_shift := 0
var _old_page := 0.0
var _shift_frame := 0      # the frame _clock_shift was set in: the containers sort in that frame, later it is stale
var list: VBoxContainer
var pad: MarginContainer             # round the list: keeps the cards SCROLL_GAP clear of the scroll bar (_gutter)
var _costs := {}                     # id -> cost Label
var _bodies := {}                    # id -> the row's HBox (dimmed when locked)
var _cost_text := {}                 # id -> its plain cost text
var _locked := {}                    # id -> "Research X first"
var _short := {}                     # id -> short_text: the colony stock can't pay its cost right now (fs-rc 3a)
var _cost_raw := {}                  # id -> the catalog cost ({res_id: n} or per-resource Array)
var _tips := {}                      # id -> the row's base tooltip (name and cost)
var _descs := {}                     # id -> its catalog "desc" (kinds that have one; shown through Charter.desc)
var _tech_n := -1
var _text_w := TEXT_W_MIN
var _k := 0                          # ui scale the row boxes were styled for
var _cit_on := false                 # citizens on in the refreshed sim (the note, tags and tooltip lines follow it)
var _cit_note: VBoxContainer         # under the title: the Public / Family key (filled on first citizens on; hidden off)
var _jobs := {}                      # lane v021-J4: id -> true for the wage-jobs kinds' rows (made on first jobs-on world)
var _cit_tags := {}                  # id -> its row's crest chip + "Families" (family-built kinds; made on first on)
var _modern := {}                    # lane v021-simp-build: id -> true for the v0.2.1 workshop rows (shown from their era)
var _ports := {}                     # v0.2.3 lane v023-j1: id -> true for the dock / harbour / airport rows (shown from their stage)
var _fam_of := {}                    # v0.2.4 LV-D: kind -> its level family ("homes" / "storage") for the level picker
var _fam_kinds := {}                 # family -> its placeable kinds by level, lowest first (rows that exist)
var _fam_pick := {}                  # family -> the kind shown (its level chip pressed); one row per family is shown
var _fam_chosen := {}                # family -> true once the player pressed a chip (no more highest-unlocked default)
var _chips := {}                     # kind -> [[chip Button, the kind it picks, its level], ...]: that row's level strip
var _pick_lv := {}                   # v0.2.4 wire: group -> the level chosen (its chip pressed) of the kind shown
var _multi := {}                     # group -> true: more than one row kind (homes, storage): only the chosen row shows
var _fam_top := {}                   # kind -> the highest level this world opens (Contract.top_here): no chip above it
var _chip_lock := {}                 # "kind:lv" -> why that level can't be placed yet (levels above the kind's base)
var _lvlock := {}                    # id -> why the row's chosen level can't be placed yet (a row at its base: none)
var _names := {}                     # id -> its name Label
var _base_name := {}                 # id -> the catalog name (the row at its own base level)
var _base_cost := {}                 # id -> [the catalog cost, its text]
var hand_lv := -1                    # the level of the building in hand (main.build_lv; -1 = the kind's base)
var cat_strip: HFlowContainer        # lane fs-int (a): one chip per category; a click scrolls its heading to the top
var _cat_chips := {}                 # category -> its chip Label ("Cat_<category>"); hidden while no row of it shows
var _cat_of := {}                    # id -> its category (the chip of a category hides when none of its rows show)

func _init() -> void:
	name = "BuildDock"
	theme_type_variation = &"GamePanel"
	mouse_filter = Control.MOUSE_FILTER_STOP     # clicks and the wheel on the dock never reach the world
	var col := VBoxContainer.new()
	GameTheme.set_sep(col, 3)
	add_child(col)
	var title := Label.new()
	title.name = "Title"
	title.text = "BUILD"
	GameTheme.set_font(title, 2)
	title.mouse_filter = Control.MOUSE_FILTER_IGNORE
	col.add_child(title)
	_cit_note = VBoxContainer.new()
	_cit_note.name = "CitNote"
	GameTheme.set_sep(_cit_note, 1)
	_cit_note.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_cit_note.visible = false
	col.add_child(_cit_note)
	# v0.2.3 polish3: a 1 art px seam closes the header; the list scrolls (and clips) below it. Without it a row scrolled
	# half out read as drawn under the big "BUILD" title (polish2-build-list-1280: "Research Power first" cut under it).
	var seam := HSeparator.new()
	seam.name = "HeaderSeam"
	GameTheme.set_sep(seam, 1)
	seam.mouse_filter = Control.MOUSE_FILTER_IGNORE
	col.add_child(seam)
	# Lane fs-int (a) (qa-1216 Confusing 13): the list is ~2,200 px tall at 1280x720 in a ~260 px window and Outpost /
	# Dock sat ~60 wheel notches down. A strip of category chips jumps straight to a group (its heading to the top),
	# and one wheel notch over the list moves about one row (_on_scroll_input), not the engine's page / 8.
	cat_strip = HFlowContainer.new()
	cat_strip.name = "CatStrip"
	cat_strip.add_theme_constant_override(&"h_separation", 5 * GameTheme.ui_scale)   # (set_sep sets "separation": not a flow's)
	cat_strip.add_theme_constant_override(&"v_separation", 0)
	col.add_child(cat_strip)
	scroll = ScrollContainer.new()
	scroll.name = "DockScroll"
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.clip_contents = true          # (the default, kept explicit: rows never draw over the header)
	scroll.gui_input.connect(_on_scroll_input)
	scroll.get_v_scroll_bar().changed.connect(_scroll_range_changed)
	scroll.get_v_scroll_bar().gui_input.connect(_on_bar_input)
	scroll.scroll_ended.connect(_rest_near)      # a finger let go of the list
	col.add_child(scroll)
	list = VBoxContainer.new()
	list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	GameTheme.set_sep(list, 2)
	pad = MarginContainer.new()
	pad.name = "ListPad"
	pad.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	pad.mouse_filter = Control.MOUSE_FILTER_IGNORE
	pad.add_child(list)
	scroll.add_child(pad)
	_gutter()
	var hint := Label.new()
	hint.name = "Hint"
	hint.text = "Click: place   Drag: pan\nRight-click / Esc: drop\nDel: cancel a site"
	GameTheme.set_font(hint, 1)
	hint.modulate = Color(1, 1, 1, 0.75)
	hint.mouse_filter = Control.MOUSE_FILTER_IGNORE
	col.add_child(hint)
	_build_rows()
	WholeRows.watch(list)                # lane nits-1224: no row cut in half at the list's edges

func follow_clock(dy: int) -> void:
	_clock_shift = 0
	var bar := scroll.get_v_scroll_bar()
	if dy == 0 or bar.max_value <= bar.page:   # nothing scrolls: the whole list is in view and moves with the dock
		return
	if dy < 0:
		# Scroll up before the larger page clamps the value near the end.
		scroll.scroll_vertical += dy
	else:
		# The extra room to scroll down only exists once the page shrinks.
		_old_page = bar.page
		_clock_shift = dy
		_shift_frame = Engine.get_process_frames()

func _scroll_range_changed() -> void:
	if _clock_shift > 0 and Engine.get_process_frames() > _shift_frame + 1:
		_clock_shift = 0   # the page never got shorter for the clock: a later size change is not its business
	if _clock_shift > 0 and scroll.get_v_scroll_bar().page < _old_page:
		scroll.scroll_vertical += _clock_shift
		_clock_shift = 0

func _build_rows() -> void:
	var cats: Array = []
	var by_cat := {}
	var w := TEXT_W_MIN
	for e in Contract.picker_catalog() + Contract.catalog_transport():   # v0.2.3: ports join Transport after the bridges
		var c := String(e.get("category", "Buildings"))
		if not by_cat.has(c):
			by_cat[c] = []
			cats.append(c)
		by_cat[c].append(e)
		w = maxi(w, PixelFont.text_width(String(e.get("name", e.id))) + 2)
		if Defs.is_modern_kind(String(e.id)) or Defs.is_town_plant(String(e.id)):
			_modern[String(e.id)] = true
		if bool(e.get("transport", false)):
			_ports[String(e.id)] = true
	_text_w = mini(w, TEXT_W_MAX)
	for c in cats:
		var h := Label.new()
		h.name = "Heading_" + c
		h.text = c
		GameTheme.set_font(h, 1)
		h.add_theme_color_override("font_color", HEADING)
		h.mouse_filter = Control.MOUSE_FILTER_IGNORE
		list.add_child(h)
		_make_chip(c)
		for e in by_cat[c]:
			_cat_of[String(e.id)] = c
			var r := _make_row(e)
			r.visible = not _modern.has(String(e.id)) and not _ports.has(String(e.id))   # lane v021-simp-build: workshops wait for their era (refresh); v0.2.3 ports for their stage
			list.add_child(r)
	_make_level_picker()

# --- Level picker (v0.2.4 LV-D, building-levels 3.9) ---------------------------------------------------------------
## One entry per levelled family that has more than one placeable kind (homes: Shelter L0 / House L1 / Stone house L2;
## storage: Storage L1 / Warehouse L2): only the chosen level's row is shown, with a "Level" chip strip under its cost.
## The strip defaults to the highest unlocked level until the player presses a chip. A chip press shows that level's
## row and puts it in the hand. Locked levels' chips are greyed (their row's lock line says why).
## v0.2.4 wire: every kind with levels gets the strip (level_chips): homes / storage add their top kind's levels above
## its base (Stone house L3-L7, Warehouse L3-L7), every other kind its own levels (Woodcutter L1-L4). A row shown at a
## level above its kind's base names the level and costs C(L) (Levels.cost); picking it holds (kind, lv) and
## game/main.gd sends Commands.place(..., lv). A level still gated greys its chip and its row says why.

## The placeable (kind, level) pairs of family `fam`, lowest first. Today: the family's own kinds at their base level.
static func place_levels(fam: String) -> Array:
	var out: Array = []
	var ks: Array = Levels.FAMILY_KIND.get(fam, [])
	for i in ks.size():
		if String(ks[i]) != "":
			out.append([String(ks[i]), i])
	return out

## Every chip of group `key`, lowest first, as [kind, lv]: a family with kinds (homes, storage) = its kinds at their
## base levels then its top kind's higher levels; any other kind with levels = its own levels. [] = no levels.
static func level_chips(key: String) -> Array:
	if Levels.FAMILY_KIND.has(key):
		var out := place_levels(key)
		var top := String(Levels.FAMILY_KIND[key].back())
		for l in range(Levels.base_level(top) + 1, Levels.max_level(top) + 1):
			out.append([top, l])
		return out
	var out2: Array = []
	if Levels.has_levels(key) and not Levels.FAMILY_KIND.has(Levels.family(key)):
		for l in range(Levels.base_level(key), Levels.max_level(key) + 1):
			out2.append([key, l])
	return out2

func _make_level_picker() -> void:
	var groups: Array = Levels.FAMILY_KIND.keys()
	for id in rows:
		if Levels.has_levels(String(id)) and not Levels.FAMILY_KIND.has(Levels.family(String(id))):
			groups.append(String(id))
	for fam in groups:
		var ks: Array = []
		var kinds: Array = []
		for pr in level_chips(String(fam)):
			if rows.has(pr[0]):
				ks.append(pr)
				if not kinds.has(pr[0]):
					kinds.append(pr[0])
		if ks.size() < 2:
			continue
		_fam_kinds[fam] = ks
		if kinds.size() > 1:
			_multi[fam] = true
		for id in kinds:
			_fam_of[id] = fam
			var chips: Array = []
			var strip := HFlowContainer.new()   # wire: up to 8 chips (homes L0-L7) wrap inside the text column
			strip.name = "LevelPicker"
			var lab := Label.new()
			lab.text = "Build as level:"
			GameTheme.set_font(lab, 1)
			lab.add_theme_color_override("font_color", COST_TEXT)
			lab.mouse_filter = Control.MOUSE_FILTER_IGNORE
			strip.add_child(lab)
			for pr2 in ks:
				var b := Button.new()
				b.name = "Lv%d" % int(pr2[1])
				b.text = str(int(pr2[1]))
				b.toggle_mode = true
				b.focus_mode = Control.FOCUS_NONE
				GameTheme.set_font(b, 1)
				b.tooltip_text = "Level %d: %s" % [int(pr2[1]), _level_title(String(pr2[0]), int(pr2[1]))]
				b.pressed.connect(choose_level.bind(String(fam), String(pr2[0]), int(pr2[1])))
				strip.add_child(b)
				chips.append([b, String(pr2[0]), int(pr2[1])])
			_chips[id] = chips
			(_costs[id] as Control).get_parent().add_child(strip)
		# Lane ui-left: the lowest level until the first refresh knows what is unlocked (_default_pick). Showing a level
		# loads its picture, so starting at the top loaded every family's tall art in every game.
		_fam_pick[fam] = String(ks[0][0])
		_pick_lv[fam] = int(ks[0][1])
		_show_family(String(fam))

## Lane fix-1222: another world: forget the levels picked and the locks. The next refresh works both out from that world.
func reset_picks() -> void:
	_fam_chosen.clear()
	_chip_lock.clear()
	_fam_top.clear()
	_tech_n = -1
	for fam in _fam_kinds:
		_fam_pick[fam] = String(_fam_kinds[fam][0][0])
		_pick_lv[fam] = int(_fam_kinds[fam][0][1])
		_show_family(String(fam))

static func _level_title(kind: String, l: int) -> String:
	var nm := Levels.level_name(kind, l)
	return nm if nm != "" else String(Defs.bdef(kind).get("name", kind))

var _shown_lv := {}                  # row id -> the level its row shows (none or -1 = the base level)
var _row_icons := {}                 # row id -> its icon TextureRect

## A level chip pressed: show that level's row and hold it (a locked level only shows its row and why).
## l < 0 = the kind's base level.
func choose_level(fam: String, kind: String, l := -1) -> void:
	if not _fam_kinds.has(fam):
		return
	_fam_chosen[fam] = true
	_fam_pick[fam] = kind
	_pick_lv[fam] = l if l >= 0 else Levels.base_level(kind)
	_show_family(fam)
	pick(kind)

## The level a pick of row `id` holds: its strip's chosen level (-1 = none, or the kind's base level).
func level_of_pick(id: String) -> int:
	var g := String(_fam_of.get(id, ""))
	if g == "" or String(_fam_pick.get(g, "")) != id:
		return -1
	var l := int(_pick_lv.get(g, -1))
	return -1 if l == Levels.base_level(id) else l

## The family's chosen row shown, its other rows hidden; every strip's chips pressed on the chosen level, greyed when locked.
func _show_family(fam: String) -> void:
	var want := String(_fam_pick.get(fam, ""))
	var wl := int(_pick_lv.get(fam, -1))
	var done := {}
	for pr in _fam_kinds.get(fam, []):
		var id := String(pr[0])
		if done.has(id):
			continue
		done[id] = true
		if _multi.has(fam):
			(rows[id] as Control).visible = id == want
		for ch in _chips.get(id, []):
			var kid := String(ch[1])
			var held := kid == want and int(ch[2]) == wl
			(ch[0] as Button).set_pressed_no_signal(held)
			(ch[0] as Button).visible = held or int(ch[2]) <= int(_fam_top.get(kid, Levels.MAX_LV))
			(ch[0] as Button).modulate = LOCKED_TINT if _locked.has(kid) or _chip_lock.has("%s:%d" % [kid, int(ch[2])]) else Color.WHITE
	if rows.has(want):
		_row_level(want, wl)

## Row `id` shown at level l: its base (catalog name and cost) or the level's name, C(L) and lock line.
func _row_level(id: String, l: int) -> void:
	if not _names.has(id):
		return
	var nm: String
	if l < 0 or l == Levels.base_level(id):
		nm = String(_base_name[id])
		_cost_raw[id] = _base_cost[id][0]
		_cost_text[id] = String(_base_cost[id][1])
		_lvlock.erase(id)
	else:
		nm = "%s (L%d)" % [_level_title(id, l), l]
		_cost_raw[id] = Levels.cost(id, l)
		_cost_text[id] = Contract.cost_text(_cost_raw[id])
		var why := String(_chip_lock.get("%s:%d" % [id, l], ""))
		if why != "":
			_lvlock[id] = why
		else:
			_lvlock.erase(id)
	(_names[id] as Label).text = wrap_art(nm, _wrap_w())
	if _row_icons.has(id):               # v0.2.4 wire: never the L1 icon for a level above the base
		(_row_icons[id] as TextureRect).texture = Inventory.level_icon(id, l)
	_tips[id] = "%s\n%s" % [nm, _cost_text[id]]
	_shown_lv[id] = l
	_restate(id)

## The pair of `fam` shown by default: its highest unlocked level (the lowest when none is unlocked), [kind, lv].
## The town's kiln, cement works and glassworks start at level 1: higher ones take goods nobody makes yet.
func _default_pick(fam: String) -> Array:
	var ks: Array = _fam_kinds[fam]
	if Defs.TOWN_MAKERS.has(fam):
		return ks[0]
	for i in range(ks.size() - 1, -1, -1):
		if not _locked.has(String(ks[i][0])) and not _chip_lock.has("%s:%d" % [String(ks[i][0]), int(ks[i][1])]):
			return ks[i]
	return ks[0]

## The family kind shown right now (tests / QA).
func family_shown(fam: String) -> String:
	return String(_fam_pick.get(fam, ""))

## Lane v021-J4: the wage-jobs kinds (Defs.catalog_jobs: School, University, Clinic) join the list under their
## category ("Civic") the first time a jobs-on world is refreshed, and hide again in a world with jobs off. Listed
## while still locked, like every other row ("Research Writing first").
var _jobs_head: Label = null

func _make_jobs_rows() -> void:
	var at := list.get_child_count()
	var cat := ""
	for e in Defs.catalog_jobs():
		var c := String(e.get("category", "Civic"))
		if c != cat:
			cat = c
			var h = list.get_node_or_null("Heading_" + c)
			if h == null:
				h = Label.new()
				h.name = "Heading_" + c
				h.text = c
				GameTheme.set_font(h, 1)
				h.add_theme_color_override("font_color", HEADING)
				h.mouse_filter = Control.MOUSE_FILTER_IGNORE
				list.add_child(h)
				_jobs_head = h
				_make_chip(c)
				at = list.get_child_count()
			else:
				at = h.get_index() + 1
				while at < list.get_child_count() and not String(list.get_child(at).name).begins_with("Heading_"):
					at += 1
		_cat_of[String(e.id)] = c
		var r := _make_row(e)
		list.add_child(r)
		list.move_child(r, at)
		at += 1
		_jobs[String(e.id)] = true
		_restyle(r)

## A jobs kind's lock: "Research Writing first" until the colony's tech unlocks it (Tech.kind_unlocked), "" after.
static func jobs_locked_text(sim, id: String) -> String:
	var col = Contract.colony(sim)
	var tech = col.tech if col != null else null
	if tech == null or tech.kind_unlocked(id):
		return ""
	var node := String(Defs.bdef(id).get("tech", ""))
	return "Research %s first" % (tech.name_of(node) if node != "" else "more")

func _make_row(e: Dictionary) -> Control:
	var id := String(e.id)
	var r := PanelContainer.new()
	r.name = "Row_" + id
	r.theme_type_variation = &"Slot"
	r.mouse_filter = Control.MOUSE_FILTER_STOP
	r.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	var hb := HBoxContainer.new()
	GameTheme.set_sep(hb, 3)
	hb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	r.add_child(hb)
	_bodies[id] = hb
	var ic := TextureRect.new()
	ic.texture = Inventory.icon(id)
	_row_icons[id] = ic                  # v0.2.4 wire: the chosen level's sprite (_row_level)
	ic.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	ic.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	ic.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	GameTheme.set_min(ic, Vector2(ICON, ICON))
	ic.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	ic.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hb.add_child(ic)
	var v := VBoxContainer.new()
	GameTheme.set_sep(v, 0)
	v.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hb.add_child(v)
	var n := Label.new()
	n.text = wrap_art(String(e.get("name", id)), _wrap_w())
	_names[id] = n
	_base_name[id] = String(e.get("name", id))
	GameTheme.set_font(n, 1)
	GameTheme.set_min(n, Vector2(_text_w, 0))
	n.mouse_filter = Control.MOUSE_FILTER_IGNORE
	v.add_child(n)
	var cost := Label.new()
	_cost_raw[id] = e.get("cost", {})
	_cost_text[id] = Contract.cost_text(_cost_raw[id])
	if bool(e.get("per_tile", false)):   # v0.2.2: a bridge's price is per deck tile
		_cost_text[id] += " a tile"
	cost.text = wrap_art(_cost_text[id], _wrap_w())
	_base_cost[id] = [_cost_raw[id], _cost_text[id]]
	GameTheme.set_font(cost, 1)
	GameTheme.set_min(cost, Vector2(_text_w, 0))
	cost.add_theme_color_override("font_color", COST_TEXT)
	cost.modulate = Color(1, 1, 1, 0.85)
	cost.mouse_filter = Control.MOUSE_FILTER_IGNORE
	v.add_child(cost)
	_costs[id] = cost
	_tips[id] = "%s\n%s" % [String(e.get("name", id)), _cost_text[id]]
	if e.has("desc"):
		_descs[id] = String(e.desc)
	r.tooltip_text = _tip(id)
	r.gui_input.connect(_on_row_input.bind(id))
	rows[id] = r
	return r

func _on_row_input(ev: InputEvent, id: String) -> void:
	if ev is InputEventMouseButton and ev.pressed and ev.button_index == MOUSE_BUTTON_LEFT:
		pick(id)
		accept_event()

## A row clicked: hold that building (locked ones can't be picked).
func pick(id: String) -> void:
	if id == "" or is_locked(id) or not rows.has(id):
		return
	picked.emit(id)

func is_locked(id: String) -> bool:
	return _locked.has(id) or _lvlock.has(id)

## Why row `id` can't be picked ("" = it can): its kind's research, or its chosen level's gate.
func _lock_of(id: String) -> String:
	return String(_locked.get(id, _lvlock.get(id, "")))

## True while the colony stock can't pay for `id` (refresh() keeps it current; locked rows are never short).
func is_short(id: String) -> bool:
	return _short.has(id)

## The row of `kind` framed (SlotSelected), every other one plain. lv: the hand's level (-1 = the kind's base); the
## kind's strip follows it.
func set_hand(kind: String, lv := -1) -> void:
	var l := lv if lv >= 0 else Levels.base_level(kind)
	if kind == hand and l == hand_lv:
		return
	hand_lv = l
	if _fam_of.has(kind) and (String(_fam_pick.get(_fam_of[kind], "")) != kind or int(_pick_lv.get(_fam_of[kind], -1)) != l):   # LV-D: a level picked elsewhere (E)
		_fam_pick[_fam_of[kind]] = kind
		_pick_lv[_fam_of[kind]] = l
		_show_family(String(_fam_of[kind]))
	if kind == hand:
		return
	if rows.has(hand):
		(rows[hand] as Control).theme_type_variation = &"Slot"
		_restyle(rows[hand])          # the margin override holds a copy of the old box: re-make it
	hand = kind
	if rows.has(hand):
		(rows[hand] as Control).theme_type_variation = &"SlotSelected"
		_restyle(rows[hand])

## Locks (on open and when research finishes), affordability (every call: the stock changes any time) and the row
## margins for the current ui scale. A row's controls are touched only when its lock / short state changes.
func refresh(sim) -> void:
	if NoColony.cover(get_child(0) as Container, sim != null and "colony" in sim and not Contract.has_colony(sim)):
		return
	var n := Inventory._menu_key(sim) if sim != null else -1
	var all := false
	var on := UiApi.on(sim)
	if on != _cit_on:                    # citizens on/off for this sim changed: note, tags, every tooltip
		_cit_on = on
		all = true
		if on and _cit_note.get_child_count() == 0:
			_make_cit_marks()
		_cit_note.visible = on
		for id in _cit_tags:
			(_cit_tags[id] as Control).visible = on
	var jon := UiApi.jobs_on(sim)        # lane v021-J4: the School / University / Clinic rows follow the jobs system
	if jon and _jobs.is_empty():
		_make_jobs_rows()
		n = -2 if n == _tech_n else n    # their locks are new: compute them below
	for id in _jobs:
		if (rows[id] as Control).visible != jon:
			(rows[id] as Control).visible = jon
	if _jobs_head != null and _jobs_head.visible != jon:
		_jobs_head.visible = jon
	if n != _tech_n:
		_tech_n = n
		all = true
		for id in rows:
			var txt := (jobs_locked_text(sim, id) if _jobs.has(id) else Contract.locked_text(sim, id)) if sim != null else ""
			if txt != "":
				_locked[id] = txt
			else:
				_locked.erase(id)
		_chip_lock.clear()                 # v0.2.4 wire: the levels above a kind's base wait for their gate
		var col = Contract.colony(sim) if sim != null and "colony" in sim else null
		for fam in _fam_kinds:
			for pr in _fam_kinds[fam]:
				var kid := String(pr[0])
				_fam_top[kid] = Contract.top_here(col, kid, Levels.base_level(kid))
				if int(pr[1]) != Levels.base_level(kid):
					var why := Levels.place_level_error(col, kid, int(pr[1]))
					if why != "":
						_chip_lock["%s:%d" % [kid, int(pr[1])]] = why[0].to_upper() + why.substr(1)
		for fam in _fam_kinds:             # v0.2.4 LV-D: the level picker's default and greyed chips follow research
			if not _fam_chosen.has(fam) and String(_fam_of.get(hand, "")) != String(fam):
				var d: Array = _default_pick(String(fam))
				_fam_pick[fam] = String(d[0])
				_pick_lv[fam] = int(d[1])
			_show_family(String(fam))
		for id in _modern:                 # lane v021-simp-build: a workshop row shows from its era on
			var on_era := Contract.modern_shown(sim, id)
			if (rows[id] as Control).visible != on_era:
				(rows[id] as Control).visible = on_era
		for id in _ports:                  # v0.2.3: a port row shows once its node is researched or researchable
			var on_stage := Contract.transport_shown(sim, id)
			if (rows[id] as Control).visible != on_stage:
				(rows[id] as Control).visible = on_stage
	if rows.has(Contract.LANDMINE):        # the landmine waits for mines in the armoury (any refresh: no tech change)
		var mb := Contract.defence_block(sim, Contract.LANDMINE) if sim != null else ""
		if mb != String(_locked.get(Contract.LANDMINE, "")):
			if mb != "":
				_locked[Contract.LANDMINE] = mb
			else:
				_locked.erase(Contract.LANDMINE)
			_restate(Contract.LANDMINE)
	if sim != null and rows.has("outpost"):
		_sync_outpost(sim)
	for id in rows:
		# merge lv-port: v024's is_locked (level rows lock too) + main's fs-rc short tooltip text
		var short: bool = not is_locked(id) and not can_afford(sim, _cost_raw[id])
		# lane fs-rc (3a): the tooltip names what is short and, when the store has no room for it, says so; re-read
		# while short so the counts follow the sim
		var st := short_text(sim, _cost_raw[id]) if short else ""
		if short == _short.has(id) and st == String(_short.get(id, "")) and not all:
			continue
		if short:
			_short[id] = st
		else:
			_short.erase(id)
		_restate(id)
	if _k != GameTheme.ui_scale:
		_k = GameTheme.ui_scale
		for id in rows:
			_restyle(rows[id])
		cat_strip.add_theme_constant_override(&"h_separation", 5 * _k)
		_gutter()
	_sync_chips()

## stone-dry: the outpost's price is the town's own answer (its stone may be due in logs); a line under it and its
## tooltip say why.
const OUTPOST_WHY := "no rock left near home"
var _cost_why := {}                       # row id -> the short reason under its cost
func _sync_outpost(sim) -> void:
	var cost = Contract.price(sim, "outpost", _cost_raw["outpost"])
	var txt := Contract.cost_text(cost)
	if txt == String(_cost_text["outpost"]):
		return
	var why := Contract.price_why(sim, "outpost")
	_cost_raw["outpost"] = cost
	_cost_text["outpost"] = txt
	_cost_why["outpost"] = "" if why == "" else OUTPOST_WHY
	_tips["outpost"] = "%s\n%s" % [Contract.entry("outpost").name, txt] + ("\n" + why if why != "" else "")
	_restate("outpost")

## One row's look from its lock / short state: tint, cost line (text and colour), cursor and tooltip.
func _restate(id: String) -> void:
	var lock := _lock_of(id)
	var short := _short.has(id)
	(_bodies[id] as Control).modulate = LOCKED_TINT if lock != "" else (SHORT_TINT if short else Color.WHITE)
	var l: Label = _costs[id]
	l.text = wrap_art(lock if lock != "" else String(_cost_text[id]), _wrap_w())
	if lock == "" and String(_cost_why.get(id, "")) != "":
		l.text += "\n" + wrap_art(String(_cost_why[id]), _wrap_w())
	l.add_theme_color_override("font_color", LOCK_TEXT if lock != "" else (ColonyHud.WARN if short else COST_TEXT))
	var r: Control = rows[id]
	r.mouse_default_cursor_shape = Control.CURSOR_ARROW if lock != "" else Control.CURSOR_POINTING_HAND
	var st := String(_short.get(id, ""))             # fs-rc 3a: "short: stone 0/20 (storage full)"
	r.tooltip_text = _tip(id) + ("\nNot enough in stock yet: the site waits for its materials" if short else "") \
		+ ("\nS" + st.substr(1) if short and st != "" else "") \
		+ ("\n" + cit_tip(id) if _cit_on else "")

## A row's base tooltip: name, cost and its description (lane th-text: the Town Hall's follows the world, Charter.desc).
func _tip(id: String) -> String:
	return String(_tips[id]) + (("\n" + Charter.desc(id, Levels.desc(id, int(_shown_lv.get(id, -1)), String(_descs[id])), _cit_on)) if _descs.has(id) else "")

## Lane pub-priv: the key under the title (one line since lane fs-fix-ui: both chips and words, the sentences in its
## tooltip; no wider than a row, so it never widens the dock) and the crest chip + "Families" under the cost of every
## family-built kind's row.
func _make_cit_marks() -> void:
	# lane fs-fix-ui (item 5): one line, "[chip] Public [chip] Family ?", the two sentences on hover. Wrapped, the key
	# took 5 lines and pushed the list's last rows (Outpost) off a 720 / 1080 screen.
	var key := HBoxContainer.new()
	key.name = "Key"
	GameTheme.set_sep(key, 6)
	key.mouse_filter = Control.MOUSE_FILTER_PASS
	key.tooltip_text = KEY_PUBLIC + "\n" + KEY_FAMILY
	key.add_child(Inventory.own_key(true))
	key.add_child(Inventory.own_key(false))
	var q := Label.new()
	q.name = "Help"
	q.text = "?"
	GameTheme.set_font(q, 1)
	q.add_theme_color_override("font_color", COST_TEXT)
	q.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	q.mouse_filter = Control.MOUSE_FILTER_IGNORE
	key.add_child(q)
	_cit_note.add_child(key)
	for id in rows:
		if not Inventory.families_build(String(id)):
			continue
		var tag := Inventory.own_key(false, "Families")
		tag.name = "FamiliesTag"
		tag.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
		(_costs[id] as Control).get_parent().add_child(tag)
		_cit_tags[id] = tag

## Citizens on in the refreshed sim?
func cit_on() -> bool:
	return _cit_on

## The tooltip line saying who builds `id` under citizens ("" with citizens off; the same lines as E's picker).
func cit_tip(id: String) -> String:
	return String(Inventory.CIT_TIP.get(UiApi.kind_role(id), "")) if _cit_on else ""

## True when the colony stock covers `cost` ({res_id: n} or a per-resource Array). No sim or colony = affordable.
static func can_afford(sim, cost) -> bool:
	if sim == null or not ("colony" in sim) or Contract.colony(sim) == null:
		return true
	var col = Contract.colony(sim)
	var st = col.stock
	var cit = col.cit if "cit" in col else null   # lane fix-screens: citizens on = a site takes only the public share,
	if cost is Dictionary:                            # so that is what pays (the HUD bar and E's stock show the same)
		for key in cost:
			var r := Defs.res_index(key)
			if r >= 0 and r < st.size() and int(cost[key]) > (int(st[r]) if cit == null else int(cit.public_stock(r))):
				return false
	elif cost is Array:
		for r in mini(cost.size(), st.size()):
			if int(cost[r]) > (int(st[r]) if cit == null else int(cit.public_stock(r))):
				return false
	return true

## Lane fs-rc (3a; fs-fix-econ R7, seed 7: store 1213/1230): what the stock that pays a site is short of, in the sim's
## numbers, "short: stone 0/20, planks 3/10", and when the colony store has no room for the rest (the state office's
## market buys and every hauler stop at it: Colony.econ_room / room_for) why it stays short: " (storage full)", or
## " (storage has room for N)" when the store can't take the whole gap. "" when the stock covers `cost`.
static func short_text(sim, cost) -> String:
	if sim == null or not ("colony" in sim) or Contract.colony(sim) == null:
		return ""
	var col = Contract.colony(sim)
	var st = col.stock
	var cit = col.cit if "cit" in col else null
	var need := {}                                    # res index -> cost
	if cost is Dictionary:
		for key in cost:
			var r := Defs.res_index(key)
			if r >= 0 and r < st.size():
				need[r] = int(cost[key])
	elif cost is Array:
		for r in mini(cost.size(), st.size()):
			need[r] = int(cost[r])
	var parts: Array = []
	var gap := 0
	for r in need:
		var have: int = int(st[r]) if cit == null else int(cit.public_stock(r))
		if have < int(need[r]):
			parts.append("%s %d/%d" % [Defs.RES_NAMES[r], have, int(need[r])])
			gap = maxi(gap, int(need[r]) - have)
	if parts.is_empty():
		return ""
	var room := -1
	if col.has_method("econ_room"):
		room = int(col.econ_room(0))
	elif col.has_method("storage_free"):
		room = maxi(0, int(col.storage_free()))
	var why := ""
	if room == 0:
		why = " (storage full)"
	elif room > 0 and room < gap:
		why = " (storage has room for %d)" % room
	return "short: %s%s" % [", ".join(parts), why]

## `text` broken into lines no wider than `w` art px: whole ", " items first (each comma stays on the line it ends),
## words only when one item alone is too wide.
static func wrap_art(text: String, w: int) -> String:
	var items := text.split(", ")
	var toks: Array = []
	for i in items.size():
		var it: String = items[i] + ("," if i < items.size() - 1 else "")
		if PixelFont.text_width(it) <= w:
			toks.append(it)
		else:
			toks.append_array(Array(it.split(" ")))
	var lines: Array = []
	var cur := ""
	for tk in toks:
		var cand: String = tk if cur == "" else cur + " " + tk
		if cur != "" and PixelFont.text_width(cand) > w:
			lines.append(cur)
			cur = tk
		else:
			cur = cand
	if cur != "":
		lines.append(cur)
	return "\n".join(lines)

## The wrap width: the text column less 2 art px of slack (the glyph outline never reaches the column's edge).
func _wrap_w() -> int:
	return _text_w - 2

## look-lk5 #8 + lv-port-2: the cards keep SCROLL_GAP art px clear of the scroll bar, and the bar has the width its art
## is drawn for (as the inventory's). It was 2 art px wide, flush against the cards: the sliver of its dark grabber
## read as a "(" after the cost beside it ("30 stone ("), as if the line was cut. The gap is a margin round the list
## (counted in the dock's width); the scroll's own panel margin moved the bar in along with the cards. The engine lays
## the cards out as if the bar still had its thin theme width, so the margin holds the whole bar too (as the overview's).
func _gutter() -> void:
	pad.add_theme_constant_override(&"margin_right", int(GameTheme.px(Inventory.SCROLLBAR_W + SCROLL_GAP)))
	scroll.get_v_scroll_bar().custom_minimum_size.x = GameTheme.px(Inventory.SCROLLBAR_W)

## Compact rows: the theme's Slot boxes with tighter content margins (re-made at each ui scale).
func _restyle(r: Control) -> void:
	var k := GameTheme.ui_scale
	r.remove_theme_stylebox_override(&"panel")
	var sb: StyleBox = r.get_theme_stylebox(&"panel")
	if sb == null:
		return
	sb = sb.duplicate()
	sb.content_margin_left = 4 * k     # clear of the Slot frame (2 art px plus its bevel)
	sb.content_margin_right = 4 * k
	sb.content_margin_top = 4 * k
	sb.content_margin_bottom = 4 * k
	r.add_theme_stylebox_override(&"panel", sb)

## Scroll so the row of `id` shows (the hand picked by E or the wheel may sit below the fold).
## Once more on the next frame: a picked card's level buttons are laid out after this call and make it taller (lane nits-2).
func show_row(id: String) -> void:
	if not rows.has(id) or not scroll.is_inside_tree():
		return
	_bring(id)
	_show_id = id
	if not get_tree().process_frame.is_connected(_show_again):
		get_tree().process_frame.connect(_show_again, CONNECT_ONE_SHOT)

var _show_id := ""

func _show_again() -> void:
	if _show_id == hand and rows.has(_show_id) and scroll.is_inside_tree():
		_bring(_show_id)

## The shortest scroll that shows the row of `id` whole (its top, when it is taller than the list's window).
func _bring(id: String) -> void:
	var row := rows[id] as Control
	var y := _row_y(row)
	var page := scroll.size.y
	var v := float(scroll.scroll_vertical)
	if y < v or row.size.y > page:
		v = y
	elif y + row.size.y > v + page:
		v = _off_cut_card(INF, y + row.size.y - page, true)      # never at the cost of a card above it cut in two
	if int(ceilf(v)) != scroll.scroll_vertical:
		scroll.scroll_vertical = int(ceilf(v))

# --- Lane nits-2: no tall card (level buttons) rests cut at the top of the list ------------------------------------

## A row's top in the scrolled content.
func _row_y(row: Control) -> float:
	return list.position.y + row.position.y

## Where a scroll from `was` to `v` rests: `v`, unless the list's top edge would cut a card that whole_rows leaves alone
## (taller than half the window) and that fits the window. Then on the card's top or just past it: a scroll down stops
## at the top first and passes it from there; a scroll up stops past it first when that is still a step up.
func _off_cut_card(was: float, v: float, down: bool) -> float:
	var gap := float(list.get_theme_constant(&"separation"))
	for c in list.get_children():
		var row := c as PanelContainer
		if row == null or not row.visible or row.size.y <= scroll.size.y * 0.5 or row.size.y > scroll.size.y:
			continue
		var y := _row_y(row)
		var past := y + row.size.y + gap
		if v > y + 0.5 and v < past - gap - 0.5:
			if down:
				return y if was < y - 0.5 else past
			return past if past < was - 0.5 else y
	return v

## The scroll bar or a finger was let go: the nearer end of a cut card.
func _rest_near() -> void:
	var v := float(scroll.scroll_vertical)
	var a := _off_cut_card(-INF, v, true)
	var b := _off_cut_card(INF, v, true)
	if a != v or b != v:
		scroll.scroll_vertical = int(ceilf(a if v - a < b - v else b))

func _on_bar_input(ev: InputEvent) -> void:
	var mb := ev as InputEventMouseButton
	if mb != null and mb.button_index == MOUSE_BUTTON_LEFT and not mb.pressed:
		_rest_near()

# --- Lane fs-int (a): category chips + one row per wheel notch ---------------------------------------------------

## A category chip in the strip: its name in the heading colour; a left click jumps the list to that group.
func _make_chip(c: String) -> void:
	if _cat_chips.has(c):
		return
	var l := Label.new()
	l.name = "Cat_" + c
	l.text = c
	GameTheme.set_font(l, 1)
	l.add_theme_color_override("font_color", HEADING)
	l.mouse_filter = Control.MOUSE_FILTER_STOP
	l.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	l.tooltip_text = "Jump to %s" % c
	l.gui_input.connect(_on_chip_input.bind(c))
	cat_strip.add_child(l)
	_cat_chips[c] = l

func _on_chip_input(ev: InputEvent, c: String) -> void:
	if ev is InputEventMouseButton and ev.pressed and ev.button_index == MOUSE_BUTTON_LEFT:
		jump_to(c)
		accept_event()

## A chip shows while at least one row of its category does (ports before their stage, jobs kinds when jobs are off).
func _sync_chips() -> void:
	var any := {}
	for id in rows:
		if (rows[id] as Control).visible:
			any[String(_cat_of.get(id, ""))] = true
	for c in _cat_chips:
		var on := any.has(c)
		if (_cat_chips[c] as Control).visible != on:
			(_cat_chips[c] as Control).visible = on

## Scroll the list so the heading of category `c` sits at the top of the window (clamped at the end of the list).
## True when the category has a heading.
func jump_to(c: String) -> bool:
	var h := list.get_node_or_null("Heading_" + c) as Control
	if h == null:
		return false
	_clock_shift = 0
	scroll.scroll_vertical = int(h.position.y)
	return true

## One wheel notch = about one row (the shortest shown row's height plus the list's gap; 1 art px of slack).
## v024-carry: the shortest, not the first: v0.2.4's level strips make a levelled row 2-5x a plain one (the homes
## row with its 8 chips set a 392 px notch at 1920x1080, more than the list's whole window).
func wheel_step() -> int:
	var k := GameTheme.ui_scale
	var gap: int = list.get_theme_constant(&"separation")
	var best := 0
	for c in list.get_children():
		if c is PanelContainer and (c as Control).visible and (c as Control).size.y > 0.0:
			var h := int((c as Control).size.y)
			if best == 0 or h < best:
				best = h
	return best + gap if best > 0 else 26 * k

func _on_scroll_input(ev: InputEvent) -> void:
	var mb := ev as InputEventMouseButton
	if mb == null or not mb.pressed or mb.shift_pressed or mb.ctrl_pressed:
		return
	if mb.button_index != MOUSE_BUTTON_WHEEL_UP and mb.button_index != MOUSE_BUTTON_WHEEL_DOWN:
		return
	var f: float = mb.factor if mb.factor > 0.0 else 1.0
	var d := int(round(float(wheel_step()) * f))
	var down := mb.button_index == MOUSE_BUTTON_WHEEL_DOWN
	var was := scroll.scroll_vertical
	scroll.scroll_vertical = int(ceilf(_off_cut_card(was, was + (d if down else -d), down)))
	scroll.accept_event()
