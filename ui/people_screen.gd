extends CanvasLayer
## The People screen (lane cit-ui, plan phase 2 CIT-UI) takes slot 4 with citizens on. Tab = slot 4 in single player only.
## With citizens off, ui/cit_ui.gd restores the colony overview to slot 4. Here, "Colony overview" opens it.
## Families as numbered crest colours, no names (Owen 12-05: businesses get names only at the charter).
## Left: every family (crest, number, size, what it is busy with). Right: the picked family's card: members, home and
## where it stands, what each member is doing, its open project and WHY (the plan's legibility point: Owen must see
## why a family did something: its last decision lines, newest first), approval and petition, needs, the goods it
## owns in the depots (its claims) and its buildings. Bottom: the town log's newest lines.
## Every value is the live card from sim/citizens/ui_api.gd (read-only); the screen sends no commands.
## Cost: closed = nothing (hidden, processing off). Open = one refresh every POLL_S: labels written only on change,
## rows rebuilt only when the family list or the reasons change.

signal open_overview
signal closed

const NoColony = preload("res://ui/no_colony.gd")   # lane space2: the one line for a player with no colony
const EUI = preload("res://ui/econ/econ_ui.gd")
const UiApi = preload("res://sim/citizens/ui_api.gd")
const CitWhy = preload("res://ui/cit_why.gd")
const DC = preload("res://sim/citizens/defs_cit.gd")
const Defs = preload("res://sim/defs.gd")
const Sun = preload("res://sim/sun.gd")
const Contract = preload("res://ui/contract.gd")
const GameTheme = preload("res://ui/game_theme.gd")
const PlayersPanel = preload("res://ui/players_panel.gd")
const Notables = preload("res://ui/people_notables.gd")   # lane notable: the "Notable people" side of this screen

const PANEL_ART := Vector2(600, 284)
const LIST_ART := Vector2(184, 214)
const LIST_THIN := 140              # nits-3: the list's width in a page under THIN_ART art px across (a phone)
const THIN_ART := 440
const TALL_ART := 600              # nits-3: a phone page in a window this tall (art px) shows every line of Work and Doing next
const EconPhone = preload("res://ui/econ/econ_phone.gd")
const GameMenuBar = preload("res://ui/menu_bar.gd")
const Inventory = preload("res://ui/inventory.gd")
const NewsRoom = preload("res://ui/news_room.gd")   # phone-hud: room for news on the open page
const POLL_S := 0.5
const REASONS_SHOWN := 6
const WHY_ART_H := 10 * (REASONS_SHOWN + 1)   # art px: one pixel-font line (10) per row of the Why list
const LOW_LIST := 60                # edge-032: the least a window too low for the page leaves the families' list
const WHY_MIN := 30                 # nits-3: the least a narrow page leaves the Why list (3 lines; the rest scrolls)
const LOG_SHOWN := 2
const WORK_LINES := 5               # lane v021-J4: the Work row's member lines (the tooltip has them all)
## v021-simp-names (simplicity review fix 7): plain row names; the node names (Row_plan, D_goods, ...) stay.
const ROW_HEADS := {"plan": "Doing next", "goods": "Stock", "owns": "Buildings"}
const PLAN_LINES := 2               # polish-1210b: the "Doing next" row wraps to this many lines (the tooltip has it all)
## What a job id means in a sentence (DC.Job: none, work, gather, build, crew). Job.NONE = "resting" (lane fix-screens:
## the family's review "rests: needs met"; the HUD's "(N resting)" counts the same people, ColonyHud.idle_parts).
const JOB_WORDS := ["resting", "working at their buildings", "gathering by hand", "building", "in the works crew"]
const NEED_WORDS := ["Food", "Shelter", "Warmth", "Tools", "Comfort", "Wants"]
## lane fix-screens: the footer log and the Why list's "Day N" rows in a readable dark ink on the parchment (EUI.note's
## MUTED grey read faint); the build dock's cost colour (Inventory.COST_TEXT).
const DIM_TEXT := Color("#4a3b2c")

## look-lk5b #5: the screen's other secondary lines (header counts, "4 or Esc to close", a family's Approval, the jobs
## summary, "No decisions yet") were EUI.note's MUTED #6e5a4a (~4.7:1, read grey); they take GameTheme.TEXT_MUTED
## (~6.8:1). The log and the "Day N" rows keep DIM_TEXT (~7.7:1), so nothing on this screen reads under 6.8:1.
static func _ink(l: Label) -> Label:
	l.add_theme_color_override(&"font_color", GameTheme.TEXT_MUTED)
	return l

var sim_getter: Callable
var root: Control
var panel: PanelContainer
var _overview_btn: Button
var info: Label
var jobs_label: Label                # lane v021-J4: the jobs summary under the title (jobs-on worlds only)
var work_row: HBoxContainer          # lane v021-J4: the family's Work row (jobs-on worlds only)
var list_box: VBoxContainer
var rows := {}                     # hid -> Button
var selected := 0                  # hid shown on the right (0 = the first family)
var detail: VBoxContainer
var none_label: Label
var d_title: Label
var d_crest: TextureRect
var d := {}                        # key -> value Label (tests read these)
var need_bars: Array = []
var why_box: VBoxContainer
var log_label: Label
var polls := 0
var _sig := {}
var _open := false
var _why_art := float(WHY_ART_H)   # the Why list's height the shown family asks for, art px
var _narrow := Vector2.ZERO        # nits-3: the narrow layout in use (page art px, ui scale); x = 0: desktop
var _top: HBoxContainer
var _list_col: VBoxContainer
var _center: CenterContainer
var _body: HBoxContainer
var _side: ScrollContainer         # edge-032: round the shown family or person; scrolls only in a window too low for the page
var _tall := PANEL_ART.y           # the page's height, art px
var _needs: GridContainer
var _since := 0.0
var _crest_api = null
var _log_raw := "\u0001"          # the town log lines the footer was made from (rebuilt only when they change)
var notables = Notables.new()
var side := "families"             # or "notables": which side shows
var side_btns := {}                # side -> Button
var players_btn: Button            # "Players": multiplayer only (opens the shared Players panel)

func _init() -> void:
	layer = 8
	root = Control.new()
	root.name = "PeopleRoot"
	GameTheme.apply(root).rescaled.connect(func(_s): _fit())    # nits-3: the scaler can answer a resize after _fit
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
	_center = center
	panel = PanelContainer.new()
	panel.name = "PeoplePanel"
	panel.theme_type_variation = &"GamePanel"
	GameTheme.set_min(panel, PANEL_ART)
	center.add_child(panel)
	var col := EUI.vbox(panel, 3)
	var top := EUI.hbox(col, 6)
	_top = top
	var title := Label.new()
	title.text = "People"
	title.theme_type_variation = &"PanelTitle"
	title.mouse_filter = Control.MOUSE_FILTER_IGNORE
	top.add_child(title)
	info = EUI.note(top, "")
	info.name = "Info"
	_ink(info)
	EUI.spacer(top)
	players_btn = EUI.button(top, "Players")
	players_btn.name = "OpenPlayers"
	players_btn.tooltip_text = "Who is in this world, online or not"
	players_btn.visible = false
	players_btn.pressed.connect(open_players)
	var ov := EUI.button(top, "Colony overview")
	ov.name = "OpenOverview"
	_overview_btn = ov
	ov.pressed.connect(func(): open_overview.emit())
	_ink(EUI.note(top, "4 or Esc to close"))
	jobs_label = EUI.note(col, "")                  # lane v021-J4: the jobs summary (jobs-on worlds only)
	_ink(jobs_label)
	jobs_label.name = "JobsSummary"
	jobs_label.visible = false
	var body := EUI.hbox(col, 6)
	_body = body
	var lc := EUI.vbox(body, 1)
	GameTheme.set_min(lc, LIST_ART)
	_list_col = lc
	var sides := EUI.hbox(lc, 2)
	for it in [["families", "Families"], ["notables", "Notable people"]]:
		var sb := EUI.button(sides, it[1])
		sb.name = "Side_" + String(it[0])
		sb.toggle_mode = true
		sb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		sb.pressed.connect(show_side.bind(String(it[0])))
		side_btns[it[0]] = sb
	(side_btns["families"] as Button).set_pressed_no_signal(true)
	list_box = EUI.scroll(lc, Vector2(LIST_ART.x, LIST_ART.y - 18))
	list_box.name = "List"
	_side = ScrollContainer.new()
	_side.name = "SideScroll"
	_side.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_side.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_side.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_side.clip_contents = false
	body.add_child(_side)
	var shown := EUI.hbox(_side, 6)
	shown.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	shown.size_flags_vertical = Control.SIZE_EXPAND_FILL
	detail = EUI.vbox(shown, 2)
	detail.name = "Detail"
	detail.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_build_detail()
	none_label = EUI.label(shown, "No families yet.")
	none_label.visible = false
	notables.build(lc, shown, Vector2(LIST_ART.x, LIST_ART.y - 18))
	log_label = EUI.note(col, "")
	log_label.name = "TownLog"
	log_label.clip_text = true
	log_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	log_label.add_theme_color_override(&"font_color", DIM_TEXT)
	GameTheme.set_min(log_label, Vector2(PANEL_ART.x - 16, 18))
	log_label.vertical_alignment = VERTICAL_ALIGNMENT_TOP
	NewsRoom.add(panel, _body, [_body])
	root.visible = false
	set_process(false)

func _build_detail() -> void:
	var h := EUI.hbox(detail, 4)
	if _crest_api == null:
		_crest_api = load("res://ui/cit_ui.gd")
	d_crest = _crest_api.crest_rect(h, 1)
	d_title = EUI.heading(h, "")
	d_title.name = "FamilyTitle"
	EUI.spacer(h)
	d["approval"] = _ink(EUI.note(h, ""))
	for k in ["members", "home", "doing", "work", "plan", "petition", "goods", "owns"]:
		var r := EUI.hbox(detail, 4)
		r.name = "Row_" + k
		var head := EUI.cell(r, String(ROW_HEADS.get(k, k.capitalize())), 56)   # 56: "Doing next" whole
		head.name = "H_" + k
		var v := EUI.label(r, "")
		v.name = "D_" + k
		v.clip_text = true
		v.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		v.mouse_filter = Control.MOUSE_FILTER_PASS     # the full text on hover when a long line is trimmed
		if k == "work":
			# lane v021-J4: one line per member (job / school / looking for work, skill, credentials); jobs-on worlds only
			v.clip_text = false
			v.text_overrun_behavior = TextServer.OVERRUN_NO_TRIMMING
			v.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			v.max_lines_visible = WORK_LINES
			v.vertical_alignment = VERTICAL_ALIGNMENT_TOP
			head.vertical_alignment = VERTICAL_ALIGNMENT_TOP
			head.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
			r.visible = false
			work_row = r
		if k == "plan":
			# polish-1210b: the plan + its reasons ("Supplying house: not enough beds (4 for 4 people); in the ring
			# round ...") is longer than the row at every size: it wraps to PLAN_LINES lines instead of "ro...".
			# No clip / overrun: an autowrapped label with either reports a one-line minimum height and overlaps.
			v.clip_text = false
			v.text_overrun_behavior = TextServer.OVERRUN_NO_TRIMMING
			v.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			v.max_lines_visible = PLAN_LINES
			v.vertical_alignment = VERTICAL_ALIGNMENT_TOP
			head.vertical_alignment = VERTICAL_ALIGNMENT_TOP
			# polish-1210c: and one line tall at the top of the row, so "Doing next" reads on the first line like the other
			# headings (filling the 2-line row, it was drawn centred between the lines).
			head.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
		d[k] = v
	var g := EUI.grid(detail, 6, 2)
	g.name = "Needs"
	_needs = g
	for i in DC.TIERS:
		EUI.cell(g, NEED_WORDS[i], 40, true)
		var b := EUI.bar(g, 40)
		b.max_value = DC.BP
		b.tooltip_text = NEED_WORDS[i] + " need met"
		need_bars.append(b)
	EUI.heading(detail, "Why (newest first)")
	# lane fs-fix-ui (item 7): tall enough for the Day row + REASONS_SHOWN lines, so the list is not cut off at the
	# news strip when the card above it grows (jobs-on Work row, rent line); a longer list still scrolls.
	why_box = EUI.scroll(detail, Vector2(0, WHY_ART_H))
	why_box.name = "Why"

## Godot turns processing on at ready for a script with _process: closed screens stay off.
func _ready() -> void:
	set_process(_open)
	get_viewport().size_changed.connect(_fit)
	_fit()

## nits-3: a window narrower than the page (1024x768 is 512 art px across): the page takes its width, and the parts that
## are too long go on to a second line. Wide windows keep the desktop page. Lane edge-032: a window too low for the page (a
## phone on its side) gets one as tall as the room above the menu bar, and what is said of the family scrolls in it.
func _fit() -> void:
	if not root.is_inside_tree():
		return
	var w := EconPhone.narrow(root.get_viewport().get_visible_rect().size, PANEL_ART.x)
	var k := float(GameTheme.ui_scale)
	var now := Vector2(w, k if w > 0.0 else 0.0)
	var lw := float(LIST_THIN) if w > 0.0 and w < THIN_ART else LIST_ART.x
	var view := root.get_viewport().get_visible_rect().size
	var tall := minf(PANEL_ART.y, floorf((view.y - GameMenuBar.reserve_px(view)) / k) - 8.0)
	var low := tall < PANEL_ART.y
	_center.offset_bottom = -GameMenuBar.reserve_px(view) if low else 0.0
	if now != _narrow or tall != _tall:
		if _narrow.x > 0.0:
			EconPhone.restore(panel)
			_needs.columns = 6
		_narrow = now
		_tall = tall
		_side.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_RESERVE if low else ScrollContainer.SCROLL_MODE_DISABLED     # A14: the bar coming up moves no word
		_side.clip_contents = low
		_body.size_flags_vertical = Control.SIZE_EXPAND_FILL if low else Control.SIZE_FILL
		GameTheme.set_min(panel, Vector2(_page_w(), tall))
		GameTheme.set_min(log_label, Vector2(_page_w() - 16, 18))
		GameTheme.set_min(_list_col, Vector2(lw, 0.0 if low else LIST_ART.y))
		for sc: Control in [list_box.get_parent(), notables.list_box.get_parent()]:
			GameTheme.set_min(sc, Vector2(lw, float(LOW_LIST) if low else LIST_ART.y - 18))
		GameTheme.set_min(why_box.get_parent(), Vector2(0, _why_art))
	# a phone's thin column needs more lines for the same words, and an upright phone has the height for them
	var whole := w > 0.0 and w < THIN_ART and root.get_viewport().get_visible_rect().size.y >= TALL_ART * k
	d.work.max_lines_visible = -1 if whole else WORK_LINES
	d.plan.max_lines_visible = -1 if whole else PLAN_LINES
	var thin := w > 0.0 and w < THIN_ART     # phone-hud: the town log goes on to another line on every thin page
	if not thin and EconPhone.touched(log_label):
		EconPhone.restore(log_label)
	if w <= 0.0:
		return
	var sb := panel.get_theme_stylebox(&"panel")
	var room := w * k - (sb.get_minimum_size().x if sb != null else 0.0)
	var bar := (Inventory.SCROLLBAR_W + 1) * k
	EconPhone.settle(_top, room)
	EconPhone.settle(jobs_label, room)
	if thin:                                 # phone-tables: a phone's page cut the town log's lines at its right edge
		EconPhone.settle(log_label, room)
	for box: Control in [list_box, notables.list_box]:
		EconPhone.settle(box, lw * k - bar)
	var side_w := room - (lw + 6.0) * k - (bar if low else 0.0)
	while _needs.columns > 2 and _needs.get_combined_minimum_size().x > side_w:
		_needs.columns -= 2                  # a need's word and its bar stay together
	for box: Control in [detail, notables.detail]:
		for ch in box.get_children():
			if ch is ScrollContainer:         # keeps its own scroll: only what is in it is fitted
				EconPhone.settle(ch.get_child(0), side_w - bar)
			else:
				EconPhone.settle(ch, side_w)
	# the second lines made the page taller: the Why list gives that back, so the page stays off the menu bar
	var vp := root.get_viewport().get_visible_rect().size
	var over := panel.get_combined_minimum_size().y - (vp.y - GameMenuBar.reserve_px(vp) - 8.0 * k)
	var why: Control = why_box.get_parent()
	var had := why.custom_minimum_size.y / k
	var h := clampf(floorf(had - over / k), WHY_MIN, _why_art)
	if h != had:
		GameTheme.set_min(why, Vector2(0, h))

func _page_w() -> float:
	return _narrow.x if _narrow.x > 0.0 else PANEL_ART.x

# --- Open / close ------------------------------------------------------------------------------------------------

func open(_unused = null) -> void:
	_open = true
	root.visible = true
	_since = 0.0
	_sig.clear()
	players_btn.visible = PlayersPanel.live_session(self) != null     # single player: exactly as before
	set_process(true)
	refresh()

func close() -> void:
	if not _open:
		return
	_open = false
	root.visible = false
	set_process(false)
	var pp = PlayersPanel.find(self)
	if pp != null and pp.is_open():
		pp.close()
	closed.emit()

## The Players panel on the live session (multiplayer only; the button is hidden otherwise).
func open_players() -> void:
	var s = PlayersPanel.live_session(self)
	if s == null:
		players_btn.visible = false
		return
	PlayersPanel.shared(get_parent() if get_parent() != null else self).open(s)

func is_open() -> bool:
	return _open

## Families or notable people (the two buttons over the list).
func show_side(id: String) -> void:
	side = id
	for k in side_btns:
		(side_btns[k] as Button).set_pressed_no_signal(k == id)
	(list_box.get_parent() as Control).visible = id == "families"
	notables.show(id == "notables")
	refresh()

func select(hid: int) -> void:
	selected = hid
	_sig.erase("why")
	refresh()

func _process(delta: float) -> void:
	if not _open:
		return
	_since += delta
	if _since >= POLL_S:
		_since = 0.0
		refresh()

func _sim():
	return sim_getter.call() if sim_getter.is_valid() else null

## A family's list row: "Family 2 (2) Supplying forager" (single spaces since lane fs-fix-ui: one line more often).
static func row_text(c: Dictionary) -> String:
	return "Family %d (%d) %s" % [int(c.get("crest", 0)), int(c.get("size", 0)), state_word(c)]

## A family's one-line state for the list.
static func state_word(c: Dictionary) -> String:
	var plan: Dictionary = c.get("plan", {})
	var st := String(plan.get("state", "none"))
	if st != "none" and String(plan.get("kind", "")) != "":
		return "%s %s" % [{"siting": "Siting", "supplying": "Supplying", "building": "Building"}.get(st, st),
			_kind_name(String(plan.kind)).to_lower()]
	if int(c.get("home", 0)) == 0:
		return "No home yet"
	return "Settled"

## "2 working at their buildings, 1 building" from the card's job counts (members only, children included as idle).
static func doing_text(c: Dictionary) -> String:
	var jc: Array = c.get("job_counts", [])
	var parts: Array = []
	for j in [4, 3, 1, 2, 0]:
		if j < jc.size() and int(jc[j]) > 0:
			parts.append("%d %s" % [int(jc[j]), JOB_WORDS[j]])
	return ", ".join(parts) if not parts.is_empty() else "nothing"

static func home_text(c: Dictionary) -> String:
	if String(c.get("home_kind", "")) == "":
		return "none yet: they sleep by a campfire or a public bed"
	var dx: int = int(c.get("home_dx", 0))
	var dy: int = int(c.get("home_dy", 0))
	var where: Array = []
	if dx != 0:
		where.append("%d %s" % [absi(dx), "east" if dx > 0 else "west"])
	if dy != 0:
		where.append("%d %s" % [absi(dy), "south" if dy > 0 else "north"])
	if where.is_empty():
		return "%s, next to the landing crate" % String(c.get("home_name", _kind_name(String(c.home_kind))))
	return "%s, %s of the landing crate (tiles)" % [String(c.get("home_name", _kind_name(String(c.home_kind)))), " and ".join(where)]

func refresh() -> void:
	if not _open:
		return
	polls += 1
	var s = _sim()
	if NoColony.cover(panel.get_child(0) as Container, s != null and not Contract.has_colony(s), 1, panel, [_overview_btn]):
		_put(info, "")
		return
	if not UiApi.on(s):
		_put(info, "Citizens are off in this world")
		return
	var ids := UiApi.family_ids(s)
	var cards := {}
	for hid in ids:
		cards[hid] = UiApi.family(s, hid)
	var cr := UiApi.crew(s)
	_put(info, "%d people in %d families   Approval %d   Works crew %d" % [UiApi.people(s), ids.size(),
		UiApi.approval(s), int(cr.get("hired", 0))])
	var js := UiApi.jobs_summary(s)                 # lane v021-J4: hires, openings, credentials, houses, going wages
	jobs_label.visible = js != ""
	_put(jobs_label, _fit_summary(js))
	var sig := ""
	for hid in ids:
		var c: Dictionary = cards[hid]
		sig += "%d:%d|" % [hid, int(c.crest)]
	if not ids.has(selected):
		selected = ids[0] if ids.size() > 0 else 0
	if _sig.get("list", "") != sig and not EUI.held(list_box):
		_sig["list"] = sig
		EUI.clear(list_box)
		rows.clear()
		for hid in ids:
			var c: Dictionary = cards[hid]
			var h := EUI.hbox(list_box, 3)
			_crest_api.crest_rect(h, int(c.crest))
			var b := EUI.button(h, row_text(c))
			b.name = "Family_%d" % int(c.crest)
			b.toggle_mode = true
			b.alignment = HORIZONTAL_ALIGNMENT_LEFT
			# lane fs-fix-ui (item 7): a long plan wraps to a second line ("Supplying forag..." lost the building)
			b.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			var id: int = hid
			b.pressed.connect(func(): select(id))
			rows[hid] = b
	for hid in rows:
		if not cards.has(hid):
			continue                         # moved out while a row is held
		var b: Button = rows[hid]
		var line := row_text(cards[hid])     # lane click-1222: a new state changes the text, never the row under a click
		if b.text != line:
			b.text = line
		if b.tooltip_text != line:
			b.tooltip_text = line            # the whole line on hover
		b.set_pressed_no_signal(hid == selected)
	detail.visible = selected != 0 and side == "families"
	none_label.visible = selected == 0 and side == "families"
	if side == "notables":
		notables.refresh(s)
	elif selected != 0:
		_fill_detail(cards[selected])
	var lg := UiApi.town_log(s, LOG_SHOWN)
	if s.sun_on:
		var hx := Contract.clock_x(s)
		for i in lg.size():
			lg[i] = local_line(String(lg[i]), hx)
	lg.reverse()
	var raw := "\n".join(lg) if not lg.is_empty() else ""
	if raw != _log_raw:                  # set only when the log changes (its stamps are the HUD clock's: DC.clock_text)
		_log_raw = raw
		_put(log_label, raw)
		log_label.tooltip_text = log_label.text
		log_label.mouse_filter = Control.MOUSE_FILTER_PASS if raw != "" else Control.MOUSE_FILTER_IGNORE
	_fit()

## A town log line ("Day 3 14:20 text", stamped by the sim on the planet clock) with its stamp in local time at column x.
static func local_line(line: String, x: int) -> String:
	var p := line.split(" ", true, 3)
	if p.size() < 4 or p[0] != "Day" or not p[1].is_valid_int() or p[2].length() != 5:
		return line
	var t := DC.clock_ticks(int(p[2].substr(0, 2)) * 60 + int(p[2].substr(3, 2)))
	return "Day %d %s %s" % [Sun.local_day(int(p[1]), t, x), DC.clock_text(Sun.local_time(t, x)), p[3]]

func _fill_detail(c: Dictionary) -> void:
	d_crest.texture = _crest_api.crest_texture(int(c.crest))
	_put(d_title, "Family %d" % int(c.crest))
	_put(d["approval"], "Approval %d" % int(c.approval))
	var m: Array = []
	for k in [["adults", "adult"], ["children", "child"], ["elders", "elder"]]:
		var n: int = int(c.get(k[0], 0))
		if n > 0:
			m.append("%d %s" % [n, k[1] if n == 1 else String(k[0])])
	_put(d["members"], ", ".join(m))
	var s = _sim()
	var ten := UiApi.home_tenure(s, int(c.hid))    # lane v021-J4: "Rents from Family 3 (4 a day): House, 2 east ..."
	_put(d["home"], (ten + ": " + home_text(c)) if ten != "" else home_text(c))
	_put(d["doing"], doing_text(c))
	var wk := family_work(s, int(c.hid))
	work_row.visible = UiApi.jobs_on(s)
	_put(d["work"], wk if wk != "" else "nobody working or at school yet")
	var plan: Dictionary = c.plan
	var pt := "none"
	if String(plan.state) != "none" and String(plan.kind) != "":
		pt = "%s: %s" % [state_word(c), CitWhy.plain_reason(String(plan.reason))] if String(plan.reason) != "" else state_word(c)
	_put(d["plan"], pt)
	_put(d["petition"], ("asks for " + String(c.petition)) if String(c.petition) != "" else "none")
	_put(d["goods"], stock_text(c))
	var ow: Array = []
	var od: Dictionary = c.get("owned", {})
	for k in od:
		var nm := String(k).trim_suffix(" (site)")
		var n := int(od[k])
		var site := nm != String(k)
		if n == 1:
			ow.append(nm + (" (site)" if site else ""))
		else:   # lane v021-uipolish: "2 Houses", not "2 House"
			ow.append("%d %s%s" % [n, plural_name(nm), " (sites)" if site else ""])
	_put(d["owns"], (", ".join(ow) if not ow.is_empty() else "no buildings") + UiApi.houses_note(s, int(c.hid)))
	var sat: Array = c.sat
	for i in mini(sat.size(), need_bars.size()):
		(need_bars[i] as ProgressBar).value = int(sat[i])
	var rs: Array = c.reasons
	var sig := str(c.hid) + str(rs)
	if _sig.get("why", "") != sig:
		_sig["why"] = sig
		EUI.clear(why_box)
		if rs.is_empty():
			_ink(EUI.note(why_box, "No decisions yet: families review about every 2 game minutes."))
		for pair in CitWhy.lines(rs, c, REASONS_SHOWN):    # cit-ui2: plain words; time + raw scores in the hover
			if String(pair[1]) == "":
				EUI.note(why_box, String(pair[0])).add_theme_color_override(&"font_color", DIM_TEXT)   # the "Day N" row
				continue
			# the hover is "Day N HH:MM <whole line><scores>", on the HUD clock. v021-simp-names: the line wraps (it was
			# cut with "..." and the reason was lost); no clip / overrun, or an autowrapped label reports one line.
			var l := EUI.hover_label(why_box, String(pair[0]), String(pair[1]))
			l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			l.size_flags_horizontal = Control.SIZE_EXPAND_FILL

## Lane play-fix: the summary's first line (houses + storage) was wider than the window, so the whole screen grew past
## the right edge and cut the Why lines. Too wide: Storage goes on its own line, and the Why list (it scrolls) gives
## up that line's height so the window stays clear of the menu bar.
func _fit_summary(js: String) -> String:
	var sb := panel.get_theme_stylebox(&"panel")
	var w: float = _page_w() * GameTheme.ui_scale - (sb.get_minimum_size().x if sb != null else 0.0)
	var font := jobs_label.get_theme_font(&"font")
	var fs := jobs_label.get_theme_font_size(&"font_size")
	var wide := font.get_string_size(js.get_slice("\n", 0), HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x > w
	_why_art = WHY_ART_H - (12 if wide else 0)   # a line, and the art px that touched the menu bar
	if _narrow.x <= 0.0:                         # a narrow page: _fit gives it what the window has
		GameTheme.set_min(why_box.get_parent(), Vector2(0, _why_art))
	return js.replace("   Storage:", "\nStorage:") if wide else js

## Lane v021-uipolish: the card's Work row, UiApi.family_work's lines with member_line's pupil fix ("" with jobs off).
static func family_work(sim, hid: int) -> String:
	if not UiApi.jobs_on(sim):
		return ""
	var c = UiApi.cit(sim)
	if not c.hh.is_alive(hid):
		return ""
	var mc = UiApi.my_colony(sim)
	var lines: Array = []
	for aid in c.hh.members[hid]:
		var a = mc.agent(int(aid))
		if a == null:
			continue
		var t := member_line(sim, a)
		if t != "":
			var nm := Notables.name_only(sim, int(aid))      # lane notable: a known member reads by name
			lines.append("%s: %s" % [nm if nm != "" else UiApi.STAGE_WORDS[clampi(int(a.get("ls", 0)), 0, 2)], t])
	return "\n".join(lines)

## Lane v021-uipolish: one member's Work line (UiApi.member_jobs). A pupil's line names the skill they are studying
## (Learning, what Schools trains), not their best skill ("at the school: day 0 of 8, Learning 21 Novice", never
## "..., Farming 29 Trained"), as a hand's line names their job's skill. (UiApi is in sim/, not this lane's: the
## swap is done here; the one-line sim-side change is in handoffs/v021-uipolish.md.)
static func member_line(sim, a: Dictionary) -> String:
	var t := UiApi.member_jobs(sim, a)
	var c = UiApi.cit(sim)
	if t == "" or c.schools == null:
		return t
	var aid := int(a.id)
	var seated: bool = c.schools.seat_of(aid) > 0
	# v0.2.1 hooks (v021-int d6ab42ea): a pupil holds Job.STUDY (a.jt = the school) and walks there through the day
	if not seated and int(a.get("job", 0)) != DC.Job.STUDY:
		return t
	var ps := Array(t.split(", "))           # seated: [0] = "at the school: day d of n" (no commas), then the skill, credentials
	if not seated:
		ps.insert(0, "studying")             # Job.STUDY without a seat row yet: member_jobs wrote no school part
	var top: int = c.sk.top_skill(aid)
	var old := skill_text(c, aid, top)
	if top != DC.SK_LEARN and old != "" and ps.size() > 1 and String(ps[1]) == old:
		ps.remove_at(1)
	var learn := skill_text(c, aid, DC.SK_LEARN)
	if learn != "" and not ps.has(learn):
		ps.insert(1, learn)
	return ", ".join(ps)

## "Learning 21 Novice" ("" at level 0 or no skill), as UiApi.member_jobs writes it.
static func skill_text(c, aid: int, sk: int) -> String:
	if sk < 0:
		return ""
	var lv: int = c.sk.level(aid, sk)
	return "%s %d %s" % [DC.SKILL_NAMES[sk], lv, DC.skill_label(lv)] if lv > 0 else ""

## Lane v021-uipolish: a building name's plural for "N <name>" counts ("2 Houses", "2 Smithies", "2 Ranches";
## "Barracks", "Engine works" and other names already ending in s stay as they are).
const PLURAL_SAME := ["Storage"]
static func plural_name(nm: String) -> String:
	if nm.ends_with("s") or nm in PLURAL_SAME:
		return nm
	if nm.ends_with("sh") or nm.ends_with("ch") or nm.ends_with("x"):
		return nm + "es"
	if nm.length() >= 2 and nm.ends_with("y") and not "aeiou".contains(nm[nm.length() - 2].to_lower()):
		return nm.substr(0, nm.length() - 1) + "ies"
	return nm + "s"

static func _kind_name(kind: String) -> String:
	return String(Defs.bdef(kind).get("name", kind))

## The card's Stock row: what the family holds. A debt to the town store (lane store-sells) stands first, so a narrow row
## never cuts it off.
static func stock_text(c: Dictionary) -> String:
	var goods: Array = []
	var cl: Dictionary = c.claims
	for rid in cl:
		var r := Defs.RES_IDS.find(String(rid))
		goods.append("%s %d" % [Defs.RES_NAMES[r] if r >= 0 else String(rid), int(cl[rid])])
	var t := ", ".join(goods) if not goods.is_empty() else "nothing in the depots"
	var owed: int = int(c.get("debt", 0))
	return t if owed <= 0 else "owes the town store %s; %s" % [DC.worth_words(owed), t]

static func _put(l: Label, t: String) -> void:
	if l.text != t:
		l.text = t
		if l.mouse_filter == Control.MOUSE_FILTER_PASS:
			l.tooltip_text = t
