extends CanvasLayer
## The economy window (stage 4, lane econui): one key (G) opens it on the Overview tab; tabs for Prices, Freight, Taxes &
## levers, Contracts, Businesses, Exchange, Officials and News. Every page reads only the ECON_CONTRACT section 8
## snapshot through `source` (live sim or a fake) and acts only through Command dicts (`command` signal; main
## enqueues them like the storage screen's). Lever ownership (v021-edminister, Owen 12-11): submit(cmd) always sends;
## on a lever an official runs it toasts "You overruled <name> (<role>). He stays on." (the sim then holds that
## setting for the player until Hand back; the sim's own toast text, with how annoyed they are, replaces it a tick
## later via source.drain_overrules()). There is no confirm box; firing is only the Officials page's Fire button.
## Cost: closed = nothing (no _process; pages never update). Open = one is_same() snapshot check every
## POLL_S; a page rewrites itself only when the snapshot instance changed. A 1 s toast watcher reads econ.h
## (an int) and scans the news only when the hour changed, to toast big events (recession, crash, layoffs).
## Wiring (game/main.gd): econ_screen = EconScreen.new(); add_child(econ_screen);
##   econ_screen.command.connect(_enqueue_ui_command); econ_screen.sim_getter = func(): return sim
##   G: econ_screen.toggle(sim). Tests/shots: econ_screen.use_fake(dict) then open(null).

signal command(cmd: Dictionary)
signal closed

const NoColony = preload("res://ui/no_colony.gd")   # lane space2: the one line for a player with no colony
const EUI = preload("res://ui/econ/econ_ui.gd")
const DE = preload("res://sim/econ/defs_econ.gd")
const CE = preload("res://sim/econ/commands_econ.gd")
const OF = preload("res://sim/econ/officials.gd")
const GameTheme = preload("res://ui/game_theme.gd")
const P = preload("res://game/art/palette.gd")
const EconSource = preload("res://ui/econ/econ_source.gd")
const EconPage = preload("res://ui/econ/econ_page.gd")
const EconPhone = preload("res://ui/econ/econ_phone.gd")
const WholeRows = preload("res://ui/whole_rows.gd")
const GameMenuBar = preload("res://ui/menu_bar.gd")

const PAGES := [
	["overview", "Overview", "res://ui/econ/page_overview.gd"],
	["prices", "Prices", "res://ui/econ/page_prices.gd"],
	["freight", "Freight", "res://ui/econ/page_freight.gd"],   # v023-freightui
	["levers", "Taxes & levers", "res://ui/econ/page_levers.gd"],
	["contracts", "Contracts", "res://ui/econ/page_contracts.gd"],
	["business", "Businesses", "res://ui/econ/page_business.gd"],
	["exchange", "Exchange", "res://ui/econ/page_exchange.gd"],
	["officials", "Officials", "res://ui/econ/page_officials.gd"],
	["news", "News", "res://ui/econ/page_news.gd"],
]
const PANEL_ART := Vector2(632, 340)
## v021-fixup: the close hint names exactly the keys that close this window (game/main.gd + ui/cit_ui.gd): Esc and G
## (this script's _unhandled_key_input), 6 (menu slot 6 toggles it), and Y in a citizens world (ui/cit_ui.gd).
const HINT_CLOSE := "6, G or Esc to close"
const HINT_CLOSE_CIT := "Y, 6, G or Esc to close"
const UiApi = preload("res://sim/citizens/ui_api.gd")
const NewsRoom = preload("res://ui/news_room.gd")   # phone-hud: room for news on the open page
const TOP_ART := 10.0               # the panel sits 10 art px lower so the HUD speed badge (hud.gd, layer 10) clears its frame
const POLL_S := 0.25
## v023-econphone: a window narrower than the desktop panel (+ this margin each side, art px) gets the phone layout
## (393x852 and 320x568 run at ui_scale 1: 393 / 320 art px across). Every desktop size (1280x720, 1366x768,
## 1920x1080, 1024x600 ...) is at least 640 art px across and keeps PANEL_ART's width; its height gives way to the menu bar (ABOVE_BAR_W).
const PHONE_MARGIN := 4.0
const ABOVE_BAR_W := 1024.0        # screen px: from this width the window ends above the menu bar (lane edge-032)
## "Not running yet" text per page (EconSource.LAYERS: the layer is not in this build yet).
const IDLE_TEXT := {
	"business": "Businesses are not part of this build's economy yet.
This tab fills in by itself once firms are running.",
	"contracts": "Public contracts are not part of this build's economy yet.
This tab fills in by itself once they are running.",
	"exchange": "The stock exchange is not part of this build's economy yet.
This tab fills in by itself once it is running.",
	"officials": "Officials are not part of this build's economy yet.
This tab fills in by itself once they are running.",
}
const TOAST_S := 6.0

var source := EconSource.new()
var sim_getter: Callable           # main: func(): return sim (for the toast watcher while closed)
var root: Control
var panel: PanelContainer
var title: Label
var date_label: Label
var _header: HBoxContainer      # the title row (labels only): the toast's spot while open
var _hint: Label
var tabs: HBoxContainer
var tab_buttons := {}              # page id -> Button
var pages := {}                    # page id -> page node
var stack_scroll: ScrollContainer   # lane edge-032: round `stack`; scrolls only when a page is taller than a low window
var stack: Control                 # holds the pages
var center: CenterContainer
var charter_box: VBoxContainer     # shown before the charter
var idle_box: VBoxContainer        # shown instead of a page whose economy layer is not in the build yet
var idle_text: Label
var status_label: Label
var _status_text := ""      # last set_status message
var _status_hint := ""      # shown when there is no message (citizens note)
var toast: PanelContainer
## v023-econphone (phone layout only; all hidden on desktop): the header's second row (date + close hint, wrapped),
## a Close button (no keyboard on a phone), the tab grid (the tab buttons move here and wrap), and the one vertical
## page scroll (the pages move here and reflow to the width: econ_phone.gd).
var phone := false
var phone_fits := 0                # econ_phone fit passes run (tests)
var _top_page := ""               # the page the phone scroll last went to the top for
var _tight := false                # lane gov-phone: a phone held upright (EconPhone.upright); 1024x768 has the phone layout too, not this
var _sub: VBoxContainer
var close_btn: Button
var tabs_grid: GridContainer
var page_scroll: ScrollContainer
var page_col: VBoxContainer
var toast_label: Label
var current := "overview"
var polls := 0                     # snapshot checks while open (tests: 0 while closed)
var sent: Array = []               # every command emitted (tests read it; capped)
var _open := false
var _snap: Dictionary = {}
var _stale := {}                   # page id -> true when the snapshot changed since it last updated
var _since := 0.0
var _toast_t := 0.0
var _watch_h := -1
var _news_seq := -1
var _watch_timer: Timer

func _init() -> void:
	layer = 8
	root = Control.new()
	root.name = "EconRoot"
	var scaler := GameTheme.apply(root)
	scaler.rescaled.connect(func(_s): _rescale())
	root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(root)
	var dim := ColorRect.new()
	dim.color = Color(0.05, 0.03, 0.06, 0.55)
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	dim.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(dim)
	center = CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(center)
	panel = PanelContainer.new()
	panel.name = "EconPanel"
	panel.theme_type_variation = &"GamePanel"
	GameTheme.set_min(panel, PANEL_ART)
	center.add_child(panel)
	var col := EUI.vbox(panel, 3)

	var top := EUI.hbox(col, 6)
	top.name = "Header"
	_header = top
	title = Label.new()
	title.text = "Economy"
	title.theme_type_variation = &"PanelTitle"
	title.mouse_filter = Control.MOUSE_FILTER_IGNORE
	top.add_child(title)
	date_label = EUI.note(top, "")
	date_label.name = "Date"
	date_label.mouse_filter = Control.MOUSE_FILTER_PASS
	EUI.spacer(top)
	_hint = EUI.note(top, HINT_CLOSE)
	_hint.name = "CloseHint"
	close_btn = EUI.button(top, "Close", 15)
	close_btn.name = "CloseButton"
	close_btn.tooltip_text = "Close the economy window"
	close_btn.pressed.connect(close)
	close_btn.visible = false
	_sub = EUI.vbox(col, 1)
	_sub.name = "HeaderSub"
	_sub.visible = false

	tabs = EUI.hbox(col, 2)
	tabs.name = "Tabs"
	for p in PAGES:
		var b := EUI.button(tabs, String(p[1]), 16)
		b.name = "Tab_" + String(p[0])
		b.toggle_mode = true
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var pid: String = p[0]
		b.pressed.connect(func(): show_page(pid))
		tab_buttons[pid] = b
	tabs_grid = EUI.grid(col, 4, 2)
	tabs_grid.name = "TabsGrid"
	tabs_grid.visible = false

	stack = Control.new()
	stack.name = "Pages"
	stack.mouse_filter = Control.MOUSE_FILTER_IGNORE
	GameTheme.set_min(stack, EconPage.PAGE_SIZE)
	stack.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	stack_scroll = ScrollContainer.new()
	stack_scroll.name = "StackScroll"
	stack_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	stack_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	stack_scroll.mouse_filter = Control.MOUSE_FILTER_IGNORE
	col.add_child(stack_scroll)
	stack_scroll.add_child(stack)
	for p in PAGES:
		var pg = _make_page(String(p[0]), String(p[1]), String(p[2]))
		pg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		pg.visible = false
		stack.add_child(pg)
		pages[String(p[0])] = pg
	charter_box = EUI.vbox(null, 4)
	charter_box.name = "NoCharter"
	charter_box.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	charter_box.alignment = BoxContainer.ALIGNMENT_CENTER
	stack.add_child(charter_box)
	var h1 := EUI.heading(charter_box, "No economy yet")
	h1.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	var t1 := EUI.label(charter_box, "Money, taxes, businesses and the job market start when the camp becomes a town: research Civics,\nbuild the Town Hall, then open it and sign the town charter. Until then families keep their own goods.")
	t1.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	# v021-spendlist: what the state spends before the charter (nothing in money; the crew eats).
	var t2 := EUI.note(charter_box, "No state spending yet: it starts at the charter. The Works crew is paid in meals (Works crew tab).")
	t2.name = "NoStateSpend"
	t2.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	charter_box.visible = false
	idle_box = EUI.vbox(null, 4)
	idle_box.name = "NotRunning"
	idle_box.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	idle_box.alignment = BoxContainer.ALIGNMENT_CENTER
	stack.add_child(idle_box)
	var h2 := EUI.heading(idle_box, "Not running yet")
	h2.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	idle_text = EUI.label(idle_box, "")
	idle_text.name = "IdleText"
	idle_text.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	idle_box.visible = false
	page_scroll = ScrollContainer.new()
	page_scroll.name = "PageScroll"
	page_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	page_scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	page_scroll.visible = false
	col.add_child(page_scroll)
	NewsRoom.add(panel, page_scroll, [stack_scroll])
	page_col = EUI.vbox(page_scroll, 3)
	page_col.name = "PageCol"
	page_col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	page_col.size_flags_vertical = Control.SIZE_EXPAND_FILL
	WholeRows.watch_deep(page_col)

	status_label = EUI.note(col, "")
	status_label.name = "Status"
	status_label.clip_text = true
	status_label.mouse_filter = Control.MOUSE_FILTER_PASS
	_build_toast()
	_watch_timer = Timer.new()
	_watch_timer.wait_time = 1.0
	_watch_timer.autostart = true
	_watch_timer.timeout.connect(_watch_news)
	add_child(_watch_timer)
	root.visible = false
	set_process(false)

func _make_page(id: String, ttl: String, path: String):
	var pg
	if ResourceLoader.exists(path):
		pg = load(path).new()
	else:
		pg = EconPage.new()
		EUI.label(pg, ttl + ": coming soon")
	pg.name = "Page_" + id
	pg.screen = self
	pg.page_id = id
	pg.title = ttl
	pg.build()
	return pg

# --- Open / close / data --------------------------------------------------------------------------------------

## Open on the Overview tab (v021-simp-econ: every time). sim = the game's Sim (null with a fake).
func open(sim = null) -> void:
	if sim != null:
		source.sim = sim
	_open = true
	_poll_people(true)
	current = "overview"     # v021-simp-econ: every open starts on the Overview (advisor line first)
	root.visible = true
	_since = 0.0
	_snap = {}
	for id in pages:
		_stale[id] = true
	set_process(true)
	_relayout()
	_poll()
	_place_toast()

func close() -> void:
	if not _open:
		return
	_open = false
	_top_page = ""
	root.visible = false
	set_process(false)
	_place_toast()
	closed.emit()

func toggle(sim = null) -> void:
	if _open:
		close()
	else:
		open(sim)

func is_open() -> bool:
	return _open

## Show a fake snapshot (tests, screenshots, design review). {} = back to the live sim.
func use_fake(snap: Dictionary) -> void:
	source.fake = snap
	if _open:
		_poll()

func _process(delta: float) -> void:
	if not _open:
		return
	_since += delta
	# Lane click-1222: new figures remake a page's rows, and a button that is remade while it is held down loses the
	# click (it acts on release). So they wait for the button to come up.
	if _since >= POLL_S and not Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT):
		_since = 0.0
		_poll()
		if phone and _page_too_wide():
			fit_phone()      # a page rebuilt part of itself (a pick, a detail box): reflow what grew

## One cheap check: same snapshot instance -> nothing to do.
func _poll() -> void:
	polls += 1
	_poll_people()
	var box := panel.get_child(0) as Container
	var none: bool = source.sim != null and UiApi.my_colony(source.sim) == null
	if not none:
		NoColony.cover(box, false, 1, panel)
	var s := source.snapshot()
	if not is_same(s, _snap):
		_snap = s
		for id in pages:
			_stale[id] = true
		_apply_snapshot()
	if none:
		NoColony.cover(box, true, 1, panel)
	source.drain_refusals()   # only officials' own commands are refused now; nothing to offer
	_drain_overrules()

## Lane simp-a (review item 6): the Overview's People plaque reads the top bar's count (EUI.people_count), checked
## at most every PEOPLE_POLL_MS (the top bar's own pace) while the window is open; `force` = now (open).
const PEOPLE_POLL_MS := 500
var _people_next := 0
func _poll_people(force := false) -> void:
	var now := Time.get_ticks_msec()
	if not force and (not _open or now < _people_next):
		return
	_people_next = now + PEOPLE_POLL_MS
	if pages.has("overview") and source != null and source.sim != null:
		pages.overview.set_people(EUI.people_count(source.sim))

## Y opens this window in a citizens world (the close hint names it then). Guarded read: a colony without the
## citizens layer (or a test double without a `cit` field) is simply "no".
func _citizens_world() -> bool:
	if source == null or source.sim == null:
		return false
	var c = UiApi.my_colony(source.sim)
	return c != null and "cit" in c and c.cit != null

func _apply_snapshot() -> void:
	var on := bool(_snap.get("chartered", false))
	charter_box.visible = not on
	tabs.visible = on and not phone
	tabs_grid.visible = on and phone
	var cn := EUI.cur_name(_snap)
	var has_day: bool = source.sim != null and "day" in source.sim
	# v021-simp-econ + simp-a (review item 6): one day counter, the world's "Day N" like the top bar; chartered, the
	# charter year is its tooltip.
	date_label.tooltip_text = EUI.calendar_note(int(source.sim.day), _snap) if has_day and on else ""
	var day_t := ("Day %d" % int(source.sim.day)) if has_day else ""
	if on and cn != "":
		day_t += ("   " if day_t != "" else "") + "Currency: %s (%s)" % [cn, EUI.sym(_snap)]
	date_label.text = day_t
	_status_hint = EUI.citizens_note() if on else ""
	var close_hint := HINT_CLOSE_CIT if _citizens_world() else HINT_CLOSE
	if _hint.text != close_hint:
		_hint.text = close_hint
	_show_status()
	_update_tabs(on)
	var go := current
	if on and not (tab_buttons[go] as Button).visible:
		go = "overview"       # a tab that just emptied (last official fired) never leaves the window on a blank page
	show_page(go if on else "")

## Prices, Freight, Exchange, Businesses and Officials show only once there is something in them
## (EUI.tab_has_content); the rest always show. Run on open and on each new snapshot only.
func _update_tabs(on: bool) -> void:
	for id in EUI.CONTENT_TABS:
		(tab_buttons[id] as Button).visible = on and source.layer_running(id) and EUI.tab_has_content(_snap, id)

## True when page id's tab button is showing (tests / QA).
func tab_shown(id: String) -> bool:
	return tab_buttons.has(id) and (tab_buttons[id] as Button).visible

## Switch tab; a stale page rewrites itself from the current snapshot first.
func show_page(id: String) -> void:
	if id != "" and id != current and _status_text != "":
		set_status("")         # lane v021-govfix G9: a page's message never stays on the next page ("Cancelled contract #5.")
	if id != "":
		current = id
	var on := bool(_snap.get("chartered", false))
	var idle: bool = on and not source.layer_running(current)
	idle_box.visible = idle
	if idle:
		idle_text.text = IDLE_TEXT.get(current, "This part of the economy is not in this build yet.")
	for pid in pages:
		var vis: bool = on and pid == current and not idle
		pages[pid].visible = vis
		(tab_buttons[pid] as Button).set_pressed_no_signal(pid == current)
		if vis and _stale.get(pid, true) and _open:
			_stale[pid] = false
			pages[pid].refresh(_snap)
	if phone:
		fit_phone()
		if current != _top_page:       # new figures come every hour: they leave the page where the player scrolled it
			page_scroll.scroll_vertical = 0
	else:
		_fit_short()
		if current != _top_page:
			stack_scroll.scroll_vertical = 0
	_top_page = current

## Force a rewrite of the open page (after a command, so the "sent" state shows at once).
func refresh_current() -> void:
	if _open and pages.has(current) and bool(_snap.get("chartered", false)) and source.layer_running(current):
		pages[current].refresh(_snap)
		if phone:
			fit_phone()
		else:
			_fit_short()

# --- Commands --------------------------------------------------------------------------------------------------

## A page wants to pull a lever: always sent. On a lever an official runs (and not already held by the player) the
## toast says so at once; the official stays on.
func submit(cmd: Dictionary) -> void:
	var own: Dictionary = source.lever_owner(cmd)
	_emit(cmd)
	var auto := String(cmd.get("type", "")) == "econ_set_reserve" and int(cmd.get("n", 0)) < 0     # hands it back: nobody overruled
	if not own.is_empty() and not bool(own.get("held", false)) and not auto:
		var who := String(own.get("official", ""))
		show_toast("You overruled %s (%s). %s stays on." % [who if who != "" else "the official",
			String(own.get("role_name", "official")).to_lower(), OF.pronoun_of(who)])

## Give a held setting back to the official in role_id (key "" = all of them).
func hand_back(role_id: String, key: String = "") -> void:
	_emit(CE.hand_back(source.tick(), role_id, key))
	set_status("Handed back to the %s." % EUI.role_name(EUI.role_index(role_id)).to_lower())

## Fire the official in role_id (the Officials page's Fire button; the only way to fire).
func fire(role_id: String) -> void:
	_emit(CE.fire_official(source.tick(), role_id))
	set_status("Fired the %s." % EUI.role_name(EUI.role_index(role_id)).to_lower())

## The sim's overrule texts (with how annoyed the official is, or that they resigned): the newest one toasts.
func _drain_overrules() -> String:
	var ov: Array = source.drain_overrules()
	if ov.is_empty():
		return ""
	var txt := String((ov[ov.size() - 1] as Dictionary).get("text", ""))
	if txt != "":
		show_toast(txt)
	return txt

func _emit(cmd: Dictionary) -> void:
	sent.append(cmd)
	if sent.size() > 64:
		sent.pop_front()
	command.emit(cmd)

func set_status(text: String) -> void:
	_status_text = text
	_show_status()

## The bottom line shows the last status message, or else the standing citizens note.
func _show_status() -> void:
	status_label.text = _status_text if _status_text != "" else _status_hint
	status_label.tooltip_text = status_label.text if _status_text != "" else EUI.citizens_tip()

# --- Toast ---------------------------------------------------------------------------------------

func _build_toast() -> void:
	var holder := Control.new()
	holder.name = "ToastHolder"
	GameTheme.apply(holder)
	holder.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	holder.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(holder)
	toast = PanelContainer.new()
	toast.name = "Toast"
	toast.theme_type_variation = &"GameTooltip"
	toast.mouse_filter = Control.MOUSE_FILTER_IGNORE
	toast.set_anchors_preset(Control.PRESET_CENTER_TOP)
	toast.grow_horizontal = Control.GROW_DIRECTION_BOTH
	holder.add_child(toast)
	toast_label = Label.new()
	GameTheme.set_font(toast_label, 1)
	toast_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	toast.add_child(toast_label)
	toast.visible = false
	_rescale()

## Show a toast now (big news).
func show_toast(text: String) -> void:
	toast_label.text = text
	toast.visible = true
	_place_toast()
	_toast_t = TOAST_S
	set_process_internal(true)

## v0.2.0 QA bug 6: never over the tab row or the HUD's resource row. Closed: centred above the bottom bars
## (health / hotbar, survival_hud.gd: 76 art px up). v0.2.1: open, the panel fills the screen (PANEL_ART), so the
## old spot (the panel's bottom) half-covered the footer buttons; now it sits on the title row (labels only), in the
## gap between the date and "G or Esc to close" when it fits, its bottom kept above the tab row. Laid out from
## min sizes because the panel's rects lag a frame on open.
const TOAST_MAX_ART := 320      # as ui/hud.gd
func _place_toast() -> void:
	if toast == null or not toast.visible:
		return
	if toast_label.autowrap_mode != TextServer.AUTOWRAP_OFF:
		toast_label.autowrap_mode = TextServer.AUTOWRAP_OFF
		toast_label.custom_minimum_size.x = 0.0
	toast.reset_size()
	var view := (toast.get_parent() as Control).size
	var ts := toast.size
	var room := toast_room(view)
	if room <= 0.0:      # look-fix 3: no title-row gap (closed, or the phone layout): a sensible width, more lines
		room = minf(view.x - float(GameTheme.px(8)), float(GameTheme.px(TOAST_MAX_ART)))
	if ts.x > room:      # words-1222: wraps into the gap, never over the tabs
		toast_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		toast_label.custom_minimum_size.x = floorf(room - (ts.x - toast_label.get_combined_minimum_size().x))
		toast_label.size = Vector2(toast_label.custom_minimum_size.x, 0.0)
		toast.reset_size()
		# the label counts its lines a frame later: its height now, from the font
		ts = Vector2(toast.size.x, ts.y + float(_toast_lines() - 1) * float(toast_label.get_line_height()
			+ toast_label.get_theme_constant(&"line_spacing")))
	var y := view.y - ts.y - GameTheme.px(80)
	var x := view.x * 0.5 - ts.x * 0.5
	if _open and panel != null and _header != null:
		var r := open_header_rect(view)
		var tabs_top := r.end.y + float((_header.get_parent() as Control).get_theme_constant(&"separation"))
		y = minf(r.position.y + (r.size.y - ts.y) * 0.5, tabs_top - float(GameTheme.px(1)) - ts.y)
		var sep := float(_header.get_theme_constant(&"separation"))
		var gap_l := r.position.x + title.get_combined_minimum_size().x + date_label.get_combined_minimum_size().x + sep * 2.0
		var gap_r := r.end.x - _hint.get_combined_minimum_size().x - sep
		var spot := toast_spot(view, ts)
		if spot.x >= 0.0:
			x = spot.x
			y = spot.y
		elif ts.x <= gap_r - gap_l:
			x = (gap_l + gap_r - ts.x) * 0.5
		else:
			# v024-simp (item 14): too wide for the gap: under the tab row, never over the date and currency name
			x = r.position.x + (r.size.x - ts.x) * 0.5
			var tab_row: Control = tabs_grid if tabs_grid.visible else tabs
			y = tabs_top + tab_row.get_combined_minimum_size().y + float(GameTheme.px(1))
	toast.position = Vector2(clampf(x, 0.0, maxf(view.x - ts.x, 0.0)), maxf(y, 0.0))

func _toast_lines() -> int:
	var font := toast_label.get_theme_font(&"font")
	var fs := toast_label.get_theme_font_size(&"font_size")
	return maxi(1, roundi(font.get_multiline_string_size(toast_label.text, HORIZONTAL_ALIGNMENT_LEFT,
		toast_label.custom_minimum_size.x, fs).y / maxf(1.0, font.get_height(fs))))

## words-1222: where a message covers nothing while this window is open: the gap on the title row between the date and
## the close hint. toast_room = its width (0 = none: closed, or the phone layout); the game HUD's toast asks too.
func toast_room(view: Vector2) -> float:
	if not _open or panel == null or _header == null or close_btn.visible or not _hint.visible:
		return 0.0
	var g := _toast_gap(view)
	return maxf(0.0, g.y - g.x)

## Left and right end of that gap.
func _toast_gap(view: Vector2) -> Vector2:
	var r := open_header_rect(view)
	var sep := float(_header.get_theme_constant(&"separation"))
	return Vector2(r.position.x + title.get_combined_minimum_size().x + date_label.get_combined_minimum_size().x + sep * 2.0,
		r.end.x - _hint.get_combined_minimum_size().x - sep)

## The spot in it for a message of this size, its bottom above the tab row; (-1, -1) = it does not fit there.
func toast_spot(view: Vector2, ts: Vector2) -> Vector2:
	if ts.x > toast_room(view):
		return Vector2(-1, -1)
	var g := _toast_gap(view)
	var r := open_header_rect(view)
	var tabs_top := r.end.y + float((_header.get_parent() as Control).get_theme_constant(&"separation"))
	var y := minf(r.position.y + (r.size.y - ts.y) * 0.5, tabs_top - float(GameTheme.px(1)) - ts.y)
	return Vector2(floorf((g.x + g.y - ts.x) * 0.5), floorf(y)) if y >= 0.0 else Vector2(-1, -1)

## A message of this window's own is up (the game HUD's one waits for it: they share the gap).
func toast_up() -> bool:
	return _open and toast != null and toast.visible

## Where the open panel's title row lands on a view of this size (the centred panel's min size + its stylebox
## margins; tests + the shot tool read it).
func open_header_rect(view: Vector2) -> Rect2:
	var top := float(GameTheme.px(TOP_ART))
	var pm := panel.get_combined_minimum_size()
	var pos := Vector2((view.x - pm.x) * 0.5, top + (view.y + root.offset_bottom - top - pm.y) * 0.5)
	var sb := panel.get_theme_stylebox(&"panel")
	var ml := sb.get_margin(SIDE_LEFT) if sb != null else 0.0
	var mt := sb.get_margin(SIDE_TOP) if sb != null else 0.0
	var mr := sb.get_margin(SIDE_RIGHT) if sb != null else 0.0
	return Rect2(pos + Vector2(ml, mt), Vector2(pm.x - ml - mr, _header.get_combined_minimum_size().y))

func _notification(what: int) -> void:
	if what == NOTIFICATION_INTERNAL_PROCESS:
		_toast_t -= get_process_delta_time()
		toast.modulate.a = clampf(_toast_t, 0.0, 1.0)
		if _toast_t <= 0.0:
			toast.visible = false
			set_process_internal(false)

## Once a second: the econ hour (an int) changed -> scan the news for big items since the last seen seq.
## Before the first scan it only records the newest seq (no toasts for old news on load).
func _watch_news() -> void:
	if not source.fake.is_empty():
		return
	if sim_getter.is_valid():
		source.sim = sim_getter.call()
	var e = source.econ()
	if e == null:
		_watch_h = -1
		return
	_drain_overrules()
	var hh := int(e.h)
	if hh == _watch_h:
		return
	_watch_h = hh
	scan_news(source.snapshot())

## Toast the biggest new item (seq > the last seen); returns its text ("" = none).
func scan_news(s: Dictionary) -> String:
	var items: Array = (s.get("news", {}) as Dictionary).get("items", [])
	var top := -1
	var best: Dictionary = {}
	for it in items:
		top = maxi(top, int(it.get("seq", -1)))
		if _news_seq >= 0 and int(it.get("seq", -1)) > _news_seq and EUI.is_big(it) and best.is_empty():
			best = it
	var first := _news_seq < 0
	_news_seq = maxi(_news_seq, top)
	if first or best.is_empty():
		return ""
	var txt := EUI.news_text(s, best)
	show_toast(txt)
	return txt

func _rescale() -> void:
	if center != null:
		center.offset_top = GameTheme.px(TOP_ART)
	_relayout()
	_place_toast()

# --- Phone layout (v023-econphone) ----------------------------------------------------------------------------

func _ready() -> void:
	get_viewport().size_changed.connect(_relayout)

## The window in art px (the HUD's 640x360 canvas units at today's ui_scale).
func _view_art() -> Vector2:
	if root == null or not root.is_inside_tree():
		return Vector2.ZERO
	var v := root.get_viewport().get_visible_rect().size
	if v.x < 320.0:
		return Vector2.ZERO     # below the smallest supported window (320, colony_hud.gd's rule): a test window, desktop
	return v / float(maxi(GameTheme.ui_scale, 1))

## Desktop or phone layout for the window's width now; the phone panel fills the window less PHONE_MARGIN. Lane
## edge-032: from ABOVE_BAR_W px wide the window stands above the menu bar; a phone keeps the whole height (it has Close).
func _relayout() -> void:
	var art := _view_art()
	var want: bool = art != Vector2.ZERO and art.x < PANEL_ART.x + 2.0 * PHONE_MARGIN
	var was := _tight
	_tight = want and EconPhone.upright(root)
	var bar := 0.0
	if art != Vector2.ZERO and root.get_viewport().get_visible_rect().size.x >= ABOVE_BAR_W:
		bar = GameMenuBar.RESERVE_ART
	root.offset_bottom = -bar * GameTheme.ui_scale
	if want:
		for id in pages:
			pages[id].set_short(0)
	if want != phone:
		_set_phone(want)
	elif phone and _tight != was:
		_set_phone(false)         # the thumb sizes go with the narrow window
		_set_phone(true)
	if not phone or _tight:
		for id in pages:
			pages[id].widen(0)
	if phone:
		GameTheme.set_min(panel, Vector2(art.x - 2.0 * PHONE_MARGIN, maxf(art.y - bar - TOP_ART - 2.0 * PHONE_MARGIN, 120.0)))
		fit_phone()
	else:
		var high := PANEL_ART.y if art == Vector2.ZERO else minf(PANEL_ART.y, art.y - bar - TOP_ART)
		GameTheme.set_min(panel, Vector2(PANEL_ART.x, high))
		_fit_short()
	_place_toast()

## Lane edge-032: a window lower than PANEL_ART gives its pages less height. Their lists take that up; a page that is
## still too tall scrolls.
func _fit_short() -> void:
	var full := int(EconPage.PAGE_SIZE.y)
	var room := full
	if panel.custom_minimum_size.y < GameTheme.px(int(PANEL_ART.y)) - 0.5:
		room = mini(full, _page_room())
	for id in pages:
		pages[id].set_short(full - room)
	var need := room
	if room < full and (pages[current] as Control).visible:
		need += pages[current].over()
	GameTheme.set_min(stack, Vector2(EconPage.PAGE_SIZE.x, need))
	stack_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO if need > room else ScrollContainer.SCROLL_MODE_DISABLED
	GameTheme.set_min(stack_scroll, Vector2(0, room))

## Art px the panel leaves for a page: its height less the frame, the title row, the tabs and the status line.
func _page_room() -> int:
	var y := panel.custom_minimum_size.y - 3.0 * GameTheme.px(3) - maxf(tabs.get_combined_minimum_size().y, GameTheme.px(16))
	y -= _header.get_combined_minimum_size().y + status_label.get_combined_minimum_size().y
	var sb := panel.get_theme_stylebox(&"panel")
	if sb != null:
		y -= sb.get_margin(SIDE_TOP) + sb.get_margin(SIDE_BOTTOM)
	return floori(y / float(maxi(GameTheme.ui_scale, 1)))

func _set_phone(on: bool) -> void:
	phone = on
	close_btn.visible = on
	_sub.visible = on
	for l: Label in [date_label, _hint]:
		l.get_parent().remove_child(l)
		l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART if on else TextServer.AUTOWRAP_OFF
		if on:
			_sub.add_child(l)
	if not on:
		_header.add_child(date_label)
		_header.move_child(date_label, 1)
		_header.add_child(_hint)
		_header.move_child(_hint, close_btn.get_index())
	for p in PAGES:
		var b: Button = tab_buttons[String(p[0])]
		b.get_parent().remove_child(b)
		if not on:
			EconPhone.restore(b)     # fitted inside the tab grid; back in the one-row tabs as on desktop
		(tabs_grid if on else tabs).add_child(b)
	if not on:
		EconPhone.restore(tabs_grid)
		EconPhone.restore(status_label)
		EconPhone.restore(close_btn)
		tabs_grid.columns = 4
	var chartered := bool(_snap.get("chartered", false))
	tabs.visible = chartered and not on
	tabs_grid.visible = chartered and on
	var movers: Array = []
	for p in PAGES:
		movers.append(pages[String(p[0])])
	movers.append(charter_box)
	movers.append(idle_box)
	for c: Control in movers:
		c.get_parent().remove_child(c)
		WholeRows.release(c)         # the page scrolls now, not the lists in it (or the other way round)
		if on:
			page_col.add_child(c)
		else:
			for l in c.find_children("AxisLo", "Label", true, false):
				l.get_parent().gutter = false
			EconPhone.restore(c)
			stack.add_child(c)
			c.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	stack.visible = not on
	stack_scroll.visible = not on
	page_scroll.visible = on
	if not on:
		GameTheme.set_min(panel, PANEL_ART)

## Page width on a phone, screen px: the panel less its frame and the page scroll's bar.
func phone_page_w() -> float:
	var w := panel.custom_minimum_size.x
	var sb := panel.get_theme_stylebox(&"panel")
	if sb != null:
		w -= sb.get_margin(SIDE_LEFT) + sb.get_margin(SIDE_RIGHT)
	var vb := page_scroll.get_v_scroll_bar()
	if vb != null:
		w -= vb.get_combined_minimum_size().x
	return maxf(w, 40.0)

func _page_too_wide() -> bool:
	var w := phone_page_w() + 0.5
	for c: Control in [pages.get(current), charter_box, idle_box]:
		if c != null and c.visible and c.get_combined_minimum_size().x > w:
			return true
	return false

## Reflow the tab grid and the shown page to the phone width (repeats until nothing changes; at most 4 passes).
func fit_phone() -> void:
	if not phone:
		return
	var inner := panel.custom_minimum_size.x
	var sb := panel.get_theme_stylebox(&"panel")
	if sb != null:
		inner -= sb.get_margin(SIDE_LEFT) + sb.get_margin(SIDE_RIGHT)
	EconPhone.restore(tabs_grid)
	tabs_grid.columns = 4
	if _tight:
		EconPhone.thumbs(tabs_grid)
		EconPhone.thumbs(close_btn)
	for i in 4:
		if EconPhone.fit(tabs_grid, inner) == 0:
			break
	if _tight:                                # no tab alone on the last line
		var n: int = tabs_grid.get_children().filter(func(b): return b.visible).size()
		while tabs_grid.columns > 2 and n % tabs_grid.columns == 1:
			tabs_grid.columns -= 1
	EconPhone.fit(close_btn, inner)
	EconPhone.fit(status_label, inner)     # the status line wraps instead of clipping on a phone
	var w := phone_page_w()
	for c: Control in [pages.get(current), charter_box, idle_box]:
		if c == null or not c.visible:
			continue
		if _tight:
			EconPhone.thumbs(c)
			if c.has_method("phone_tables"):
				for table: Dictionary in c.phone_tables():
					EconPhone.cards(table, w)
		elif c.has_method("widen"):
			c.widen(int(w / GameTheme.ui_scale))
		for i in 4:
			phone_fits += 1
			if EconPhone.fit(c, w) == 0:
				break
		if _tight:                     # a chart as wide as its least width is never resized: its corner numbers keep the
			for l in c.find_children("AxisLo", "Label", true, false):     # height of the font they had before the page stood
				l.get_parent()._place_labels()
				l.get_parent().gutter = true
				l.get_parent()._fit_gutter()       # also when it was on: a page put back and fitted again lost its height
	WholeRows.note(page_col)

func _unhandled_key_input(e: InputEvent) -> void:
	if not _open or not e.is_pressed() or (e as InputEventKey).echo:
		return
	var k := (e as InputEventKey).physical_keycode
	if k == KEY_ESCAPE:
		close()
		get_viewport().set_input_as_handled()
	elif k == KEY_G:
		close()
		get_viewport().set_input_as_handled()
