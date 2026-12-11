extends CanvasLayer
## The economy window (stage 4, lane econui): one key (G) opens it on the Overview tab; tabs for Taxes & levers,
## Contracts, Businesses, Exchange, Officials and News. Every page reads only the ECON_CONTRACT section 8
## snapshot through `source` (live sim or a fake) and acts only through Command dicts (`command` signal; main
## enqueues them like the storage screen's). Lever ownership: submit(cmd) asks source.lever_owner(cmd) first;
## an official's lever opens "Run by <official>. Take back control?" and yes sends CE.fire_official then the
## command at the same tick (the queue keeps order, so the fire lands first).
## Cost: closed = nothing (no _process; pages never update). Open = one is_same() snapshot check every
## POLL_S; a page rewrites itself only when the snapshot instance changed. A 1 s toast watcher reads econ.h
## (an int) and scans the news only when the hour changed, to toast big events (recession, crash, layoffs).
## Wiring (game/main.gd): econ_screen = EconScreen.new(); add_child(econ_screen);
##   econ_screen.command.connect(_enqueue_ui_command); econ_screen.sim_getter = func(): return sim
##   G: econ_screen.toggle(sim). Tests/shots: econ_screen.use_fake(dict) then open(null).

signal command(cmd: Dictionary)
signal closed

const EUI = preload("res://ui/econ/econ_ui.gd")
const DE = preload("res://sim/econ/defs_econ.gd")
const CE = preload("res://sim/econ/commands_econ.gd")
const GameTheme = preload("res://ui/game_theme.gd")
const P = preload("res://game/art/palette.gd")
const EconSource = preload("res://ui/econ/econ_source.gd")
const EconPage = preload("res://ui/econ/econ_page.gd")

const PAGES := [
	["overview", "Overview", "res://ui/econ/page_overview.gd"],
	["levers", "Taxes & levers", "res://ui/econ/page_levers.gd"],
	["contracts", "Contracts", "res://ui/econ/page_contracts.gd"],
	["business", "Businesses", "res://ui/econ/page_business.gd"],
	["exchange", "Exchange", "res://ui/econ/page_exchange.gd"],
	["officials", "Officials", "res://ui/econ/page_officials.gd"],
	["news", "News", "res://ui/econ/page_news.gd"],
]
const PANEL_ART := Vector2(632, 340)
const TOP_ART := 10.0               # the panel sits 10 art px lower so the HUD speed badge (hud.gd, layer 10) clears its frame
const POLL_S := 0.25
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
var stack: Control                 # holds the pages
var center: CenterContainer
var charter_box: VBoxContainer     # shown before the charter
var idle_box: VBoxContainer        # shown instead of a page whose economy layer is not in the build yet
var idle_text: Label
var status_label: Label
var _status_text := ""      # last set_status message
var _status_hint := ""      # shown when there is no message (citizens note)
var confirm: PanelContainer
var confirm_text: Label
var toast: PanelContainer
var toast_label: Label
var current := "overview"
var polls := 0                     # snapshot checks while open (tests: 0 while closed)
var sent: Array = []               # every command emitted (tests read it; capped)
var _open := false
var _snap: Dictionary = {}
var _stale := {}                   # page id -> true when the snapshot changed since it last updated
var _since := 0.0
var _pending: Dictionary = {}      # command waiting on "take back control"
var _pending_role := ""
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
	_hint = EUI.note(top, "G or Esc to close")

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

	stack = Control.new()
	stack.name = "Pages"
	stack.mouse_filter = Control.MOUSE_FILTER_IGNORE
	GameTheme.set_min(stack, EconPage.PAGE_SIZE)
	col.add_child(stack)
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
	var t1 := EUI.label(charter_box, "Money, taxes, businesses and the job market start when the camp becomes a town: research Civics,\nbuild the Town Hall, then open it and sign the town charter. Until then the camp shares everything, as before.")
	t1.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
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

	status_label = EUI.note(col, "")
	status_label.name = "Status"
	status_label.clip_text = true
	status_label.mouse_filter = Control.MOUSE_FILTER_PASS
	_build_confirm()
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

## Open on the current tab (Overview the first time). sim = the game's Sim (null with a fake).
func open(sim = null) -> void:
	if sim != null:
		source.sim = sim
	_open = true
	root.visible = true
	_since = 0.0
	_snap = {}
	for id in pages:
		_stale[id] = true
	set_process(true)
	_poll()
	_place_toast()

func close() -> void:
	if not _open:
		return
	_open = false
	root.visible = false
	confirm.visible = false
	_pending = {}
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
	if _since >= POLL_S:
		_since = 0.0
		_poll()

## One cheap check: same snapshot instance -> nothing to do.
func _poll() -> void:
	polls += 1
	var s := source.snapshot()
	if not is_same(s, _snap):
		_snap = s
		for id in pages:
			_stale[id] = true
		_apply_snapshot()
	for r in source.drain_refusals():
		_offer_take_back(r, r.get("cmd", {}))

func _apply_snapshot() -> void:
	var on := bool(_snap.get("chartered", false))
	charter_box.visible = not on
	tabs.visible = on
	var cn := EUI.cur_name(_snap)
	var has_day: bool = source.sim != null and "day" in source.sim
	var world_day := ("Day %d   " % int(source.sim.day)) if has_day else ""
	date_label.tooltip_text = EUI.calendar_note(int(source.sim.day)) if has_day and on else ""
	date_label.text = (world_day + EUI.date_text(_snap) + ("   Currency: %s (%s)" % [cn, EUI.sym(_snap)] if cn != "" else "")) if on else ""
	_status_hint = EUI.citizens_note() if on else ""
	_show_status()
	var ex: Dictionary = _snap.get("exch", {})
	(tab_buttons["exchange"] as Button).disabled = false
	(tab_buttons["exchange"] as Button).tooltip_text = "" if bool(ex.get("open", false)) else "No stock exchange yet"
	show_page(current if on else "")

## Switch tab; a stale page rewrites itself from the current snapshot first.
func show_page(id: String) -> void:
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

## Force a rewrite of the open page (after a command, so the "sent" state shows at once).
func refresh_current() -> void:
	if _open and pages.has(current) and bool(_snap.get("chartered", false)) and source.layer_running(current):
		pages[current].refresh(_snap)

# --- Commands --------------------------------------------------------------------------------------------------

## A page wants to pull a lever: the player holds it -> send now; an official does -> offer to take it back.
func submit(cmd: Dictionary) -> void:
	var own: Dictionary = source.lever_owner(cmd)
	if own.is_empty():
		_emit(cmd)
		return
	_offer_take_back(own, cmd)

## Fire the official in role_id now (no command after it).
func take_back(role_id: String) -> void:
	_emit(CE.fire_official(source.tick(), role_id))
	set_status("Took back control from the %s." % EUI.role_name(EUI.role_index(role_id)).to_lower())

## Yes on the confirm box: fire, then the waiting command, same tick.
func confirm_take_back() -> void:
	if _pending_role == "":
		confirm.visible = false
		return
	var cmd := _pending
	var role := _pending_role
	_pending = {}
	_pending_role = ""
	confirm.visible = false
	_emit(CE.fire_official(int(cmd.get("tick", source.tick())), role))
	if not cmd.is_empty():
		_emit(cmd)

func cancel_take_back() -> void:
	_pending = {}
	_pending_role = ""
	confirm.visible = false

func _offer_take_back(own: Dictionary, cmd: Dictionary) -> void:
	_pending = cmd
	_pending_role = String(own.get("role_id", ""))
	var who := String(own.get("official", ""))
	confirm_text.text = "Run by %s, the %s.\nTake back control? They are fired and your change goes through." % [
		who if who != "" else "an official", String(own.get("role_name", "official")).to_lower()]
	confirm.visible = _open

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

# --- Confirm box and toast ---------------------------------------------------------------------------------------

func _build_confirm() -> void:
	var c := CenterContainer.new()
	c.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(c)
	confirm = PanelContainer.new()
	confirm.name = "TakeBack"
	confirm.theme_type_variation = &"GamePanel"
	confirm.mouse_filter = Control.MOUSE_FILTER_STOP
	c.add_child(confirm)
	var v := EUI.vbox(confirm, 4)
	EUI.heading(v, "An official runs this")
	confirm_text = EUI.label(v, "")
	var row := EUI.hbox(v, 4)
	EUI.spacer(row)
	var yes := EUI.button(row, "Take back control")
	yes.name = "TakeBackYes"
	yes.pressed.connect(confirm_take_back)
	var no := EUI.button(row, "Cancel")
	no.name = "TakeBackNo"
	no.pressed.connect(cancel_take_back)
	confirm.visible = false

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
func _place_toast() -> void:
	if toast == null or not toast.visible:
		return
	toast.reset_size()
	var view := (toast.get_parent() as Control).size
	var ts := toast.size
	var y := view.y - ts.y - GameTheme.px(80)
	var x := view.x * 0.5 - ts.x * 0.5
	if _open and panel != null and _header != null:
		var r := open_header_rect(view)
		var tabs_top := r.end.y + float((_header.get_parent() as Control).get_theme_constant(&"separation"))
		y = minf(r.position.y + (r.size.y - ts.y) * 0.5, tabs_top - float(GameTheme.px(1)) - ts.y)
		var sep := float(_header.get_theme_constant(&"separation"))
		var gap_l := r.position.x + title.get_combined_minimum_size().x + date_label.get_combined_minimum_size().x + sep * 2.0
		var gap_r := r.end.x - _hint.get_combined_minimum_size().x - sep
		x = (gap_l + gap_r - ts.x) * 0.5 if ts.x <= gap_r - gap_l else r.position.x + (r.size.x - ts.x) * 0.5
	toast.position = Vector2(clampf(x, 0.0, maxf(view.x - ts.x, 0.0)), maxf(y, 0.0))

## Where the open panel's title row lands on a view of this size (the centred panel's min size + its stylebox
## margins; tests + the shot tool read it).
func open_header_rect(view: Vector2) -> Rect2:
	var top := float(GameTheme.px(TOP_ART))
	var pm := panel.get_combined_minimum_size()
	var pos := Vector2((view.x - pm.x) * 0.5, top + (view.y - top - pm.y) * 0.5)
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
	_place_toast()

func _unhandled_key_input(e: InputEvent) -> void:
	if not _open or not e.is_pressed() or (e as InputEventKey).echo:
		return
	var k := (e as InputEventKey).physical_keycode
	if k == KEY_ESCAPE:
		if confirm.visible:
			cancel_take_back()
		else:
			close()
		get_viewport().set_input_as_handled()
	elif k == KEY_G:
		close()
		get_viewport().set_input_as_handled()
