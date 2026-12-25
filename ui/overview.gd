extends CanvasLayer
## Colony overview (4 or Esc to close). Main calls open/close/refresh. Read-only: people, stock vs capacity,
## food and productivity, buildings by kind (built, sites, workers/cap), day and time, difficulty and the
## creatures around. Never writes the sim.
## Citizens (lane pub-priv-stock, a world with sim.colony.cit): the depot holds public goods and families' goods, and
## the government (Take, builders, traders) only ever gets the public share (Colony.withdraw). So each Stock row shows
## the public share, a crest Family cell after it shows the families' share (crest red, blank at 0, FAMILY_TIP), and a
## Public / Family key sits under the Stock head: the storage screen's look (ui/storage_screen.gd). "Stored" stays the
## total (capacity is the depot's room, both shares fill it) and "Food" stays the total (families eat their own food
## first, the public food only as rations: all of it feeds people). Made the first time citizens are on; with citizens
## off the screen is as before (no extra nodes).

const NoColony = preload("res://ui/no_colony.gd")   # lane space2: the one line for a player with no colony
const FamiliesPanel = preload("res://ui/families_panel.gd")
const Defs = preload("res://sim/defs.gd")
const Levels = preload("res://sim/levels.gd")   # lane panel-1222: crew_max, a building's places at its level
const GameTheme = preload("res://ui/game_theme.gd")
const Inventory = preload("res://ui/inventory.gd")
const SurvivalHud = preload("res://ui/survival_hud.gd")
const GameMenuBar = preload("res://ui/menu_bar.gd")
const UiApi = preload("res://sim/citizens/ui_api.gd")
const Contract = preload("res://ui/contract.gd")   # lane mp-ui-s1b: MY colony / trade / hero (player 0 in single player)
const StorageScreen = preload("res://ui/storage_screen.gd")   # KEY_PUBLIC / KEY_FAMILY / FAMILY_TIP: one wording
const PlayersPanel = preload("res://ui/players_panel.gd")   # MP-UI: the shared Players panel (multiplayer only)
const EUI = preload("res://ui/econ/econ_ui.gd")
const WeatherChip = preload("res://ui/weather_chip.gd")   # lane sun-l6: drought_line
const ColonyHud = preload("res://ui/colony_hud.gd")   # polish-b: idle_parts, the HUD's unassigned / resting split

const JOBS_ROWS := ["At school", "Looking for work", "Home/kids"]   # lane v021-uipolish: the chip's groups (jobs on)
const AMBER := Color("#5e3424")   # headings on parchment: dark brown like the inventory (the old pale amber was ~1:1)
const WARN := Color(1.0, 0.55, 0.45)
const FIT_MARGIN := 4             # art px kept clear above and below the panel (and above the menu bar)
const MIN_BODY := 80              # art px of cards the body scroll keeps on a very short screen
const MIN_BUILDINGS := 60         # art px the Buildings list keeps (it scrolls inside its card)
const BAR_GAP := 3                # art px between the Buildings list's last column and its scrollbar
## Slot 4 includes the overview in both modes. With citizens on, pressing 4 again opens People (ui/cit_ui.gd).
## Tab toggles slot 4 in single player only. In multiplayer it shows the player list while held.
const FOOTER_OFF := "4 or Esc to close"
const FOOTER_CIT := "4 or Esc to close. 4 again opens People."

var root: Control
var panel: PanelContainer
var clock_label: Label
var footer: Label                  # polish-1210b: FOOTER_OFF / FOOTER_CIT (set in _apply_cit, on change only)
var players_btn: Button            # "Players": multiplayer only (opens the shared Players panel); hidden in single player
var values := {}                 # key -> value Label (tests read these)
var _stock: Array = []
var _bld_grid: GridContainer
var _tight := false              # look-fix (_tighten): blank family cells take no room
var _narrow := false             # look-fix (_tighten): the stock grid stays 3 wide
var _tight_vp := Vector2.ZERO    # the window size those two were worked out for
var _shown_n := 0                # goods shown in the stock grid
const KEY_W := 44                # art px: the least a row's name takes
const DROUGHT_W := 76            # art px: "day 2: crops at" on one line
const WholeRows = preload("res://ui/whole_rows.gd")
const EconPhone = preload("res://ui/econ/econ_phone.gd")
const NewsRoom = preload("res://ui/news_room.gd")   # phone-hud: room for news on the open page
const PHONE_ART := 560.0         # nits-2: a window narrower than this (art px) gets the cards one under the other
const PHONE_MIN := 320.0         # the smallest window the game supports (a test window is smaller: desktop)
var bld_scroll: ScrollContainer  # the Buildings card's list (QA V-2: it scrolls instead of growing the panel)
var bld_pad: MarginContainer     # lane polish-1210d: the Buildings grid's right margin = the list's scrollbar + BAR_GAP
var body: ScrollContainer        # the card row: all of it when it fits above the menu bar, else it scrolls
var _cards: Control
var _fit_key := ""
var _top: HBoxContainer          # the title row
var phone := false
var _phone_watched := false
var phone_fits := 0              # tests: how often the phone layout was worked out
var _stock_cols := 2             # nits-2b: the stock grid's columns _set_compact asked for
var _bld_sig := ""              # nits-2b: the numbers the Buildings table shows now
var _open := false
var _stock_box: VBoxContainer     # the Stock card's column (the citizens key goes under its head)
var _stock_grid: GridContainer    # v0.2.1: the Stock card's grid (2 wide, 3 wide past 16 goods shown)
var _cit_on := false              # lane pub-priv-stock: citizens on in the shown sim (public counts, family cells, key)
var cit_key: Control              # the Public / Family key under the Stock head (made on first citizens on)
var fam_cells: Array = []         # per resource: the families' share cell (chip + count) after the stock count

func _init() -> void:
	layer = 8
	root = Control.new()
	root.name = "OverviewRoot"
	GameTheme.apply(root).rescaled.connect(func(_s): _fit())
	root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(root)
	var dim := ColorRect.new()
	dim.color = Color(0.05, 0.03, 0.06, 0.45)
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	dim.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(dim)
	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(center)
	panel = PanelContainer.new()
	panel.theme_type_variation = &"GamePanel"
	panel.mouse_filter = Control.MOUSE_FILTER_STOP
	center.add_child(panel)
	var col := VBoxContainer.new()
	GameTheme.set_sep(col, 6)
	panel.add_child(col)

	var top := HBoxContainer.new()
	_top = top
	GameTheme.set_sep(top, 8)
	col.add_child(top)
	_label(top, "Colony overview", 28)
	var gap := Control.new()
	gap.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	top.add_child(gap)
	clock_label = _label(top, "", 20)
	clock_label.add_theme_color_override("font_color", AMBER)
	players_btn = EUI.button(top, "Players")
	players_btn.name = "OpenPlayers"
	players_btn.tooltip_text = "Who is in this world, online or not"
	players_btn.visible = false
	players_btn.pressed.connect(open_players)

	body = ScrollContainer.new()
	body.name = "Body"
	body.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	body.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	col.add_child(body)
	NewsRoom.add(panel, body, [body])
	var cards := HBoxContainer.new()
	_cards = cards
	GameTheme.set_sep(cards, 6)
	body.add_child(cards)
	var left := VBoxContainer.new()
	GameTheme.set_sep(left, 6)
	cards.add_child(left)

	var people := _card(left, "People")
	# simp-b 5a: "People", the top bar's word and number (EUI.people_count: people_parts[0] with jobs on, else population)
	for k in ["People", "Working"] + JOBS_ROWS + ["Idle", "Resting", "Asleep", "Children", "Beds", "Sheltered", "Downed"]:
		values[k] = _kv(people, k)
	# lane births: the card's title and its first row were the same word; now the row is the title, which gives its height to
	# the second line of Beds (the left column is as tall as a 720p screen can show)
	(people.get_child(0) as Control).visible = false
	var people_k := (values["People"] as Label).get_parent().get_child(0) as Label
	people_k.add_theme_color_override("font_color", AMBER)
	people_k.modulate = Color.WHITE
	for k in ["Resting", "Asleep", "Children"]:                 # shown with citizens on (refresh)
		(values[k] as Label).get_parent().visible = false
	for k in JOBS_ROWS:                                         # lane v021-uipolish: shown with wage jobs on (refresh)
		(values[k] as Label).get_parent().visible = false
	var beds_l := values["Beds"] as Label
	GameTheme.set_min(beds_l.get_parent().get_child(0) as Control, Vector2.ZERO)     # lane births: room for "113 for newcomers"
	beds_l.mouse_filter = Control.MOUSE_FILTER_PASS
	beds_l.tooltip_text = "People and beds. A family's own home sleeps only that family, so a newcomer needs a bed in a public home."
	var food := _card(left, "Food & work")
	for k in ["Food", "Productivity", "Drought"]:
		values[k] = _kv(food, k)
	var dry_l := values["Drought"] as Label
	dry_l.get_parent().visible = false   # lane sun-l6: shown while my colony is in one (refresh)
	dry_l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART      # look-fix: two short lines, not a wider column
	GameTheme.set_min(dry_l, Vector2(DROUGHT_W, 0))
	var around := _card(left, "Around you")
	for k in ["Grazers", "Night stalkers"]:
		values[k] = _kv(around, k)
	var game := _card(left, "Game")          # QA V-2: in the short left column (the middle one ran off a 720p screen)
	for k in ["Difficulty", "Speed"]:
		values[k] = _kv(game, k)

	var mid := VBoxContainer.new()
	GameTheme.set_sep(mid, 6)
	cards.add_child(mid)
	var stock := _card(mid, "Stock")
	_stock_box = stock
	var sg := GridContainer.new()          # two resources per row; empty ones hidden (basics always show)
	sg.columns = 2
	_stock_grid = sg
	sg.add_theme_constant_override("h_separation", 16)
	sg.add_theme_constant_override("v_separation", 4)
	stock.add_child(sg)
	for r in Defs.RES_COUNT:
		var h := HBoxContainer.new()
		GameTheme.set_sep(h, 3)
		GameTheme.set_min(h, (Vector2(150, 0)) / 2.0)   # room for 5-digit stock (the sandbox) beside the name
		sg.add_child(h)
		var ic := TextureRect.new()
		ic.texture = Inventory.good_icon(r)
		ic.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
		ic.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		GameTheme.set_min(ic, (Vector2(22, 22)) / 2.0)
		h.add_child(ic)
		var nm := _label(h, String(Defs.RES_NAMES[r]).capitalize(), 15)
		nm.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var v := _label(h, "0", 16)
		v.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		_stock.append(v)
	# lane polish-1210c: "Stored" rides on the Stock head line (right side), not a row of its own, so the middle column
	# is one row shorter and the Families card's Immigration row + pull line fit at 720p with no scroll (same fonts).
	var head := stock.get_child(0) as Label
	var head_row := HBoxContainer.new()
	head_row.name = "StockHead"
	GameTheme.set_sep(head_row, 6)
	stock.add_child(head_row)
	stock.move_child(head_row, 0)
	head.reparent(head_row, false)
	head.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	values["Stored"] = _kv(head_row, "Stored")
	values["Stored"].get_parent().size_flags_vertical = Control.SIZE_SHRINK_END   # sits on the head's baseline side
	mid.add_child(FamiliesPanel.new())   # lane families: the Families card (refreshes itself)

	var bcard := _card(cards, "Buildings")
	bld_scroll = ScrollContainer.new()
	bld_scroll.name = "BuildingsScroll"
	bld_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	bld_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	bld_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL     # as tall as the card row; the list scrolls inside
	GameTheme.set_min(bld_scroll, Vector2(0, MIN_BUILDINGS))
	bcard.add_child(bld_scroll)
	# lane polish-1210d: the list sits in a margin that keeps the scrollbar's width (+ a gap) clear on its right, so
	# when the list scrolls the bar never covers the Workers column ("1 / 12" shows in full). Set in _fit (scale).
	bld_pad = MarginContainer.new()
	bld_pad.name = "BuildingsPad"
	bld_scroll.add_child(bld_pad)
	_bld_grid = GridContainer.new()
	_bld_grid.columns = 4
	_bld_grid.add_theme_constant_override("h_separation", 14)
	_bld_grid.add_theme_constant_override("v_separation", 5)
	bld_pad.add_child(_bld_grid)
	WholeRows.watch_deep(bld_pad)
	footer = _label(col, FOOTER_OFF, 14)
	footer.name = "Footer"
	footer.modulate = Color(1, 1, 1, 0.7)
	root.visible = false

func _ready() -> void:
	get_viewport().size_changed.connect(_fit)
	_fit()

# --- Public API --------------------------------------------------------------------------------

func open(sim) -> void:
	_open = true
	root.visible = true
	players_btn.visible = PlayersPanel.live_session(self) != null     # single player: exactly as before
	refresh(sim)
	_fit()

func close() -> void:
	if not _open:
		return
	_open = false
	root.visible = false
	var pp = PlayersPanel.find(self)
	if pp != null and pp.is_open():
		pp.close()

## The Players panel on the live session (multiplayer only; the button is hidden otherwise).
func open_players() -> void:
	var s = PlayersPanel.live_session(self)
	if s == null:
		players_btn.visible = false
		return
	PlayersPanel.shared(get_parent() if get_parent() != null else self).open(s)

func is_open() -> bool:
	return _open

func refresh(sim) -> void:
	if sim == null:
		return
	var c = Contract.colony(sim)
	clock_label.text = SurvivalHud.clock_at(sim, Contract.clock_x(sim))   # lane sun-l6: local time at my home (sun off: the shared clock)
	if NoColony.cover(panel.get_child(0) as Container, c == null):
		return
	var pop := int(c.population())
	# polish-b: the HUD's split (ColonyHud.idle_parts). Citizens off: the old Idle row (orders.idle_count: ordered
	# people are not idle, lane orders2). Citizens on: Unassigned + Resting, Working = everyone else.
	var day := ColonyHud.day_parts(c)
	var ip := Vector2i(day[0], day[1])
	var cit_rows: bool = ip.y >= 0
	# Lane v021-uipolish: wage jobs on = the HUD people chip's own four groups (UiApi.people_parts, its hover words),
	# so "Working" here is the chip's "work"; Unassigned / Resting (a different split) step aside. Jobs off: as before.
	var jobs := UiApi.jobs_on(sim)
	var pp: PackedInt32Array = UiApi.people_parts(sim) if jobs else PackedInt32Array()
	_show_row("Idle", not jobs)
	for k in JOBS_ROWS:
		_show_row(k, jobs)
	if jobs:
		_put("People", str(pp[0]))
		_put("Working", str(pp[1]))
		_put("At school", str(pp[2]))
		_put("Looking for work", str(pp[3]))
		_put("Home/kids", str(pp[4]))
		var tip := ColonyHud.people_tip(pp)
		for k in ["Working"] + JOBS_ROWS:
			((values[k] as Label).get_parent() as Control).tooltip_text = tip
	else:
		_put("People", str(pop))
		_put("Working", str(pop - ip.x - maxi(ip.y, 0) - day[2] - day[3] - day[4]))   # playfix-1222: nobody asleep, hurt or small
		_put("Idle", str(ip.x))
	var idle_key := (values["Idle"] as Label).get_parent().get_child(0) as Label
	var want_key: String = "Unassigned" if cit_rows else "Idle"
	if idle_key.text != want_key:
		idle_key.text = want_key
	for k in ["Resting", "Asleep", "Children"]:
		_show_row(k, cit_rows and not jobs)
	if cit_rows and not jobs:
		_put("Resting", str(ip.y))
		_put("Asleep", str(day[2]))
		_put("Children", str(day[4]))
	_put("Beds", _beds_text(c, pop) if c.has_method("housing_capacity") else "-")
	_put("Sheltered", "%d / %d" % [int(c.sheltered_count()), int(c.shelter_capacity())])
	var down := int(c.downed_count())
	_put("Downed", str(down), WARN if down > 0 else Color.WHITE)
	var stored := int(c.stock_total())
	var cap := int(c.capacity())
	_apply_cit(c)
	var shown_n := 0
	for r in Defs.RES_COUNT:
		var n := int(c.stock[r])
		var t := n                             # all of it, or the public share with citizens
		if _cit_on:
			t = clampi(c.cit.public_stock(r), 0, n)
			var fl := (fam_cells[r] as Control).get_node("Word") as Label
			if fl.text != str(n - t):
				fl.text = str(n - t)
			(fam_cells[r] as Control).modulate.a = 1.0 if n > t else 0.0   # blank at 0 (keeps the row's width)
			(fam_cells[r] as Control).visible = n > t or not _tight        # look-fix: a tight screen has no room for blanks
		(_stock[r] as Label).text = str(t)
		var on := n > 0 or r < 4
		(_stock[r] as Label).get_parent().visible = on
		shown_n += int(on)
	# v0.2.1: past 16 goods (the 7 modern ones in stock) the grid goes 3 wide with icons + counts only (the name in the
	# row's tip), so the column stays as tall AND as wide as the old 15-good one and the Families card fits at 720p
	# v0.2.4 LV-B: past 24 (the five level goods in stock too) it goes 4 wide, so 27 goods stay 7 rows, not 9
	_shown_n = shown_n
	_set_compact(shown_n > 16, 4 if shown_n > 24 and not _narrow else 3)
	_put("Stored", "%s / %s" % [EUI.short(stored), EUI.short(cap)], WARN if stored >= cap else Color.WHITE)
	var food := int(c.stock[Defs.Res.FOOD])
	_put("Food", str(food), WARN if food < pop * 2 else Color.WHITE)
	var prod := int(c.productivity())
	_put("Productivity", "%d%%" % prod, WARN if prod < 100 else Color.WHITE)
	var dry := WeatherChip.drought_line(c)   # lane sun-l6: "Drought, day 2: crops at 80%"; "" with the weather off
	_show_row("Drought", dry != "")
	if dry != "":
		_put("Drought", dry.trim_prefix("Drought, "), WARN)
	var grazers := 0
	var stalkers := 0
	if sim.creatures != null:
		for cr in sim.creatures.list:
			if int(cr.get("k", -1)) == Defs.Creature.GRAZER:
				grazers += 1
			elif int(cr.get("k", -1)) == Defs.Creature.STALKER:
				stalkers += 1
	_put("Grazers", str(grazers))
	_put("Night stalkers", str(stalkers), WARN if stalkers > 0 else Color.WHITE)
	var d := int(sim.difficulty)
	_put("Difficulty", String(Defs.DIFFICULTY_NAMES[d]) if d >= 0 and d < Defs.DIFFICULTY_NAMES.size() else str(d))
	_put("Speed", ("%dx" % int(sim.speed)) + ("  (paused)" if bool(sim.paused) else ""))
	_fill_buildings(c)
	_fit()

## Lane pub-priv-stock: citizens on / off for the shown sim changed: the key and the family cells follow (a bool
## compare otherwise; refresh() calls it). The nodes are made the first time citizens are on.
func _apply_cit(c) -> void:   # c = MY colony (Contract.colony; UiApi.on reads player 0)
	var on: bool = c != null and c.cit != null
	if on == _cit_on:
		return
	_cit_on = on
	footer.text = FOOTER_CIT if on else FOOTER_OFF
	if on and cit_key == null:
		_make_cit_marks()
	if cit_key != null:
		cit_key.visible = on
		for fc in fam_cells:
			(fc as Control).visible = on
	_fit_key = ""

func _make_cit_marks() -> void:
	var key := HBoxContainer.new()
	key.name = "CitKey"
	GameTheme.set_sep(key, 6)
	key.mouse_filter = Control.MOUSE_FILTER_IGNORE
	key.add_child(Inventory.own_key(true, StorageScreen.KEY_PUBLIC))
	key.add_child(Inventory.own_key(false, StorageScreen.KEY_FAMILY))
	_stock_box.add_child(key)
	_stock_box.move_child(key, 1)          # under the Stock head
	cit_key = key
	for r in Defs.RES_COUNT:
		var fc := Inventory.own_key(false, "0")
		fc.name = "Family_" + String(Defs.RES_IDS[r])
		fc.mouse_filter = Control.MOUSE_FILTER_PASS
		fc.tooltip_text = StorageScreen.FAMILY_TIP
		(_stock[r] as Label).get_parent().add_child(fc)    # after the count, in the row
		fam_cells.append(fc)

## v0.2.1: compact stock grid (3 wide, icon + count, the good's name in the row tip) or the classic one (2 wide, named).
func _set_compact(on: bool, wide: int = 3) -> void:
	if _stock_grid == null:
		return
	var cols := wide if on else 2
	if _stock_cols == cols:                # nits-2b: what was asked for: a phone may show fewer, and they stay
		return
	var was_on := _stock_cols > 2
	_stock_cols = cols
	_stock_grid.columns = cols
	_stock_grid.add_theme_constant_override("h_separation", 10 if cols > 3 else 16)   # 4 wide: tighter, same card width
	if was_on == on:
		return
	for r in _stock.size():
		var h := (_stock[r] as Label).get_parent() as Control
		(h.get_child(1) as Control).visible = not on          # the name label (icon, name, count[, family cell])
		GameTheme.set_min(h, Vector2.ZERO if on else Vector2(150, 0) / 2.0)
		h.tooltip_text = String(Defs.RES_NAMES[r]).capitalize() if on else ""
		h.mouse_filter = Control.MOUSE_FILTER_PASS

## kind -> [built, sites, workers, worker cap] for every kind present.
static func building_counts(colony) -> Dictionary:
	var out := {}
	for b in colony.buildings:
		var kind := String(b.kind)
		if not out.has(kind):
			out[kind] = [0, 0, 0, 0]
		var row: Array = out[kind]
		if bool(b.get("done", true)):
			row[0] += 1
			row[2] += int(b.get("workers", 0))
			row[3] += Levels.crew_max(b) if Defs.has_kind(kind) else 0
		else:
			row[1] += 1
	return out

# --- Internals ---------------------------------------------------------------------------------

## nits-2b: refresh() calls this for every frame the screen is open; the table is made again only when a number in it moved.
func _fill_buildings(colony) -> void:
	var counts := building_counts(colony)
	var sig := str(counts)
	if sig == _bld_sig and _bld_grid.get_child_count() > 0:
		return
	_bld_sig = sig
	for ch in _bld_grid.get_children():
		_bld_grid.remove_child(ch)
		ch.queue_free()
	for h in ["Building", "Built", "Sites", "Workers"]:
		_label(_bld_grid, h, 15).add_theme_color_override("font_color", AMBER)
	var order: Array = ["crate"] + Defs.BUILD_ORDER + Defs.BUILD_ORDER_S3
	for k in counts:
		if not order.has(k):
			order.append(k)
	var any := false
	for kind in order:
		if not counts.has(kind):
			continue
		any = true
		var row: Array = counts[kind]
		_label(_bld_grid, String(Defs.bdef(kind).name) if Defs.has_kind(kind) else String(kind), 17)
		_num(str(row[0]))
		_num(str(row[1]) if row[1] > 0 else "-")
		_num("%d / %d" % [row[2], row[3]] if row[3] > 0 else "-")
	if not any:
		_label(_bld_grid, "Nothing built yet", 16)

## QA V-2: keep the panel on screen above the menu bar at every size: the root stops at the bar's reserve (as
## GameMenuBar.fit_above) and the card row gets the height the rest of the panel leaves (all of it when it fits, else
## it scrolls). Scrollbars are themed like the inventory's. Cheap when nothing changed (refresh calls it).
func _fit() -> void:
	if root == null or not root.is_inside_tree():
		return
	var vp := root.get_viewport().get_visible_rect().size
	var k := float(GameTheme.scale_for(vp))
	var reserve := GameMenuBar.reserve_px(vp)
	var frame := panel.get_theme_stylebox(&"panel").get_minimum_size().x
	var width := vp.x - 2.0 * FIT_MARGIN * k - frame
	var small := vp.x >= PHONE_MIN and vp.x / k < PHONE_ART
	if small != phone:
		_set_phone(small)
	if phone:
		var at := "phone|%s|%s|%s" % [vp, k, reserve]
		if _fit_key == at + _phone_over(width):
			return
		root.offset_bottom = -reserve
		panel.custom_minimum_size = Vector2(vp.x, vp.y - reserve) - Vector2.ONE * 2.0 * FIT_MARGIN * k
		_fit_key = at + _phone_over(width) if _fit_phone(width, k) else ""
		return
	_tighten(vp, width)
	var want := _cards.get_combined_minimum_size()
	var other := panel.get_combined_minimum_size().y - body.custom_minimum_size.y
	var key := "%s|%s|%d" % [vp, want, int(other)]
	if key == _fit_key:
		return
	_fit_key = key
	root.offset_bottom = -reserve
	for sc: ScrollContainer in [body, bld_scroll]:
		sc.get_v_scroll_bar().custom_minimum_size.x = Inventory.SCROLLBAR_W * k
	bld_pad.add_theme_constant_override("margin_right", int(ceilf((Inventory.SCROLLBAR_W + BAR_GAP) * k)))
	var avail := vp.y - reserve - 2.0 * FIT_MARGIN * k - other
	if want.y > avail:
		want.x += body.get_v_scroll_bar().get_combined_minimum_size().x
	if want.x > width:
		want.y += body.get_h_scroll_bar().get_combined_minimum_size().y
	body.custom_minimum_size = Vector2(minf(width, want.x), floorf(clampf(avail, minf(want.y, MIN_BODY * k), want.y)))

## nits-2: on a phone the panel fills the window, the cards stand one under the other and the whole of them scrolls.
func _set_phone(on: bool) -> void:
	phone = on
	_fit_key = ""
	_tight_vp = Vector2.ZERO
	WholeRows.release(_cards)
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL if on else Control.SIZE_FILL
	# nits-2d: the cards get the page's whole width, so two stand side by side where they fit (a 1024x768 window)
	_cards.size_flags_horizontal = Control.SIZE_EXPAND_FILL if on else Control.SIZE_FILL
	clock_label.get_parent().remove_child(clock_label)      # a line of its own under the title
	(_top.get_parent() if on else _top).add_child(clock_label)
	clock_label.get_parent().move_child(clock_label, 1 if on else 2)
	if on:
		body.custom_minimum_size = Vector2.ZERO
		if not _phone_watched:
			_phone_watched = true
			WholeRows.watch_deep(_cards)
	else:
		panel.custom_minimum_size = Vector2.ZERO
		for n: Control in [_top, clock_label, _cards, footer]:
			EconPhone.restore(n)
		_stock_grid.columns = _stock_cols

## True once a round changed nothing more.
func _fit_phone(width: float, k: float) -> bool:
	phone_fits += 1
	var off := EconPhone.put_off
	body.get_v_scroll_bar().custom_minimum_size.x = Inventory.SCROLLBAR_W * k
	bld_pad.add_theme_constant_override("margin_right", 0)
	for n: Control in [_top, clock_label, footer]:
		EconPhone.fit(n, width)
	var still := false
	for i in 4:
		if EconPhone.fit(_cards, width - body.get_v_scroll_bar().get_combined_minimum_size().x) == 0:
			still = true
			break
	WholeRows.note(_cards)
	return still and EconPhone.put_off == off      # a row whose button is held folds when it is let go

## nits-2b: how far each part of the phone layout reaches past the side (0 = it fits). The layout is worked out again only
## when this changes: a new number that still fits costs nothing.
func _phone_over(width: float) -> String:
	var out := ""
	for n: Control in [_top, clock_label, footer, _cards]:
		var room := width - (body.get_v_scroll_bar().get_combined_minimum_size().x if n == _cards else 0.0)
		out += "|%.1f" % maxf(n.get_combined_minimum_size().x - room - 0.5, 0.0)
	return out

## look-fix: the Buildings card's last column stays on screen. When the cards are wider than the window, the stock grid
## first drops the blank family cells, then goes from 4 wide to 3. Starts over for a new window size, never flips back
## and forth while the screen is open.
func _tighten(vp: Vector2, width: float) -> void:
	if _tight_vp != vp:
		_tight_vp = vp
		_tight = false
		_narrow = false
	var bar := body.get_v_scroll_bar().get_combined_minimum_size().x
	if not _tight and _cit_on and _cards.get_combined_minimum_size().x + bar > width:
		_tight = true
		for fc: Control in fam_cells:
			fc.visible = fc.modulate.a > 0.0
	if not _narrow and _shown_n > 24 and _cards.get_combined_minimum_size().x + bar > width:
		_narrow = true
		_set_compact(true, 3)

func _num(text: String) -> void:
	var l := _label(_bld_grid, text, 17)
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT

func _show_row(key: String, on: bool) -> void:
	var row := (values[key] as Label).get_parent() as Control
	if row.visible != on:
		row.visible = on

func _put(key: String, text: String, color: Color = Color.WHITE) -> void:
	var l: Label = values[key]
	l.text = text
	l.modulate = color

func _card(parent: Control, head: String) -> VBoxContainer:
	var box := PanelContainer.new()
	box.theme_type_variation = &"ResourceBar"
	parent.add_child(box)
	var v := VBoxContainer.new()
	GameTheme.set_sep(v, 2)
	box.add_child(v)
	_label(v, head, 20).add_theme_color_override("font_color", AMBER)
	return v

## "298 / 386, 13 for newcomers" (lane births): in a town with families most free beds are in somebody's own home. The
## newcomers' part is counted when FamiliesPanel.stop_key says so (once a day, or the beds changed) or, cross-fix c5, the
## number of people changed.
var _new_key := ""
var _new_beds := 0
func _beds_text(c, pop: int) -> String:
	var t := "%d / %d" % [pop, int(c.housing_capacity())]
	if c.get("cit_host") == null:
		return t
	var key := "%s %d" % [FamiliesPanel.stop_key(c), pop]
	if key != _new_key:
		_new_key = key
		_new_beds = int(c.cit_host.newcomer_beds())
	return "%s,\n%d for newcomers" % [t, _new_beds]

func _kv(parent: Control, key: String) -> Label:
	var h := HBoxContainer.new()
	GameTheme.set_sep(h, 6)
	parent.add_child(h)
	var k := _label(h, key, 17)
	k.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	GameTheme.set_min(k, Vector2(KEY_W, 0))
	k.modulate = Color(1, 1, 1, 0.8)
	var v := _label(h, "-", 18)
	v.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	v.name = "Value_" + key.replace(" ", "_")
	return v

func _label(parent: Control, text: String, size: int) -> Label:
	var l := Label.new()
	l.text = text
	GameTheme.set_font(l, 1 if size < 22 else 2)
	parent.add_child(l)
	return l
