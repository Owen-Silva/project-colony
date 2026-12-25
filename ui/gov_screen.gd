extends CanvasLayer
## The Government screen (lane cit-ui, plan phase 2 CIT-UI; DESIGN "People run themselves; Owen is the government").
## Menu slot 6 (G) in a world with citizens on (ui/cit_ui.gd swaps it in; citizens off = the Economy slot as today).
## Tabs: Laws (landing presets, rations, levy, shelter grant, work day, night work, immigration), Works crew (hire and
## fire with `cit_crew`; a hint when public sites wait with no crew), Priorities (public sites waiting, haul priority
## of public buildings), Petitions (approval + the families' open petitions, Grant / Decline with `cit_petition`),
## Bounties (open public bounties + a post form, `cit_bounty`), Stockpile (public / families / total per good + the
## last market day's shortages) and Economy (opens the Economy window after the charter).
## Every number is live sim state read through sim/citizens/ui_api.gd (read-only). Changes go out only as command dicts
## (`command` signal -> main enqueues), and a button shows the sim's value, never a local guess, so a refused command
## simply leaves the old value lit (the sim toasts why). Under each law a plain line says what its current value does
## (law_effect). A law the colony does not apply (UiApi.LAW_APPLIED false) shows "Coming" with its buttons disabled.
## Lane gov-laws-ui: petition answers and bounties read the sim through UiApi guards (petitions_answerable,
## bounties_on), so on a build without them the screen shows no buttons rather than failing.
## Cost: closed = nothing (hidden, processing off). Open = one refresh every POLL_S of the shown tab: labels are written
## only when their text changes and list rows are rebuilt only when the list's signature changes.

signal command(cmd: Dictionary)
signal open_econ
signal closed
signal go_to(aid: int, px: Vector2)   # roster Go: cit_ui closes us, enters Command mode on px, selects aid

const NoColony = preload("res://ui/no_colony.gd")   # lane space2: the one line for a player with no colony
const EUI = preload("res://ui/econ/econ_ui.gd")
## v021-fixup: the keys that close this screen (game/main.gd): 6 and G toggle menu slot 6, Esc closes (ui/cit_ui.gd).
const HINT_CLOSE := "6, G or Esc to close"
const HostColony = preload("res://sim/citizens/host_colony.gd")   # lane v021-crewwage: ECON_SCALE (jobs a crew member)
const UiApi = preload("res://sim/citizens/ui_api.gd")
const DC = preload("res://sim/citizens/defs_cit.gd")
const Defs = preload("res://sim/defs.gd")
const Commands = preload("res://sim/commands.gd")
const Orders = preload("res://sim/orders.gd")
const Contract = preload("res://ui/contract.gd")   # lane mp-ui-s1b: MY colony / trade / hero (player 0 in single player)
const GameTheme = preload("res://ui/game_theme.gd")
const WholeRows = preload("res://ui/whole_rows.gd")   # look-fix: a scrolling list never starts with half a row
const EconPhone = preload("res://ui/econ/econ_phone.gd")   # nits-2: reflows a page for a narrow window
const GameMenuBar = preload("res://ui/menu_bar.gd")
const MenuRegistry = preload("res://ui/menu_registry.gd")
const FireConfirm = preload("res://ui/fire_confirm.gd")   # simp-b item 8: Fire buttons ask once, fire on the 2nd press
const CE = preload("res://sim/econ/commands_econ.gd")   # lane own-levers: set_school, hand_back
const DE = preload("res://sim/econ/defs_econ.gd")
const OF = preload("res://sim/econ/officials.gd")
const NewsRoom = preload("res://ui/news_room.gd")   # phone-hud: room for news on the open page

const TABS := [["laws", "Laws"], ["crew", "Works crew"], ["priorities", "Priorities"], ["petitions", "Petitions"],
	["bounties", "Bounties"], ["stock", "Stockpile"], ["economy", "Economy"]]
## Lane simp-a (review item 5): these tabs show once they have something in them (tab_has_content); until then the
## shown tab before them ends with "<Tab> opens <when>." (a LaterTabs note). The rest always show.
const LATER_TABS := {"priorities": "once you place a public building", "bounties": "once families live in the colony",
	"stock": "once families live in the colony"}
## A 16:9 window is 360 art px high and the menu bar keeps 34 of them: a taller page lies over the bar, and no other menu can
## be clicked while it is open (tests/test_bar_clear.gd). A page with more rows scrolls inside.
const PANEL_ART := Vector2(600, 284)
const PAGE_ART := Vector2(584, 214)
const PHONE_MARGIN := 4.0          # nits-2: art px kept free each side; a window too narrow for PANEL_ART gets the phone layout
const PHONE_TALL := 0.72           # share of the height over the menu bar it takes: messages need a free row above it
const NAME_W := 70                 # art px of a law's name column
const BTN_W := 62                  # art px of a choice button
const POLL_S := 0.25
const WARN := EUI.BAD
## Landing presets (plan section 4 "Landing laws"; values are the lead's pick, Balanced = the sim's defaults).
## [id, name, laws]. What a preset means is built from its values (preset_line), never written by hand here, so it
## cannot go stale. Used by the Laws tab's Quick set row and the Landing laws card (ui/landing_laws.gd).
const PRESETS := [
	["common", "Common camp", {"rations": "equal", "levy": 4000, "shelter_grant": 1}],
	["balanced", "Balanced", {"rations": "hungry", "levy": 1500, "shelter_grant": 1}],
	["free", "Free families", {"rations": "off", "levy": 500, "shelter_grant": 0}],
]
## Plain words per law value for preset_line (what the sim does: sim/citizens/citizens.gd take_meal, deposit, _grant).
const RATION_WORDS := {"off": "no public food", "hungry": "public food if a family runs out",
	"equal": "everyone eats public food first"}
const GRANT_WORDS := {0: "no help with shelters", 1: "public help with each first shelter"}
## [law, name, [[value, label], ...], note]
const LAW_ROWS := [
	["rations", "Rations", [["off", "Off"], ["hungry", "Hungry only"], ["equal", "Equal shares"]],
		"Public food for families who run out"],
	["shelter_grant", "Shelter grant", [[0, "Off"], [1, "On"]], "Public logs for a family's first shelter"],
	["work_day", "Work day", [["short", "Short"], ["normal", "Normal"], ["long", "Long"]], "How hard everyone works"],
	["night_work", "Night work", [["home", "Home at dusk"], ["fires", "By the fires"]], "Work in campfire light"],
]
## Goods Owen may post a bounty for: [res, label].
const BOUNTY_GOODS := [[Defs.Res.FOOD, "Food"], [Defs.Res.LOGS, "Logs"], [Defs.Res.STONE, "Stone"]]
const BOUNTY_UNITS_STEP := 10
const BOUNTY_UNITS_MAX := 500
const BOUNTY_REWARD_MAX := 50
const IMMIGRATION := [["open", "Open"], ["limited", "Limited"], ["closed", "Closed"]]
const LEVY_STEP := 500
## Lane own-levers: the two school levers the sim takes from the player (econ_set_school), as steppers on the Laws page.
## [lever, name, what one step pays, [one person, several people], hover text]
const SCHOOL_ROWS := [
	["study_grant", "Study grant", "Meals a day for each student.", ["student", "students"],
		"Families with someone studying get these meals each morning, from public food.\nIf public food runs out, some of them go without."],
	["post_bonus", "Skilled post bonus", "Meals a day for each skilled worker.", ["person", "people"],
		"Works crew in a job that needs school get these meals each morning, from public food.\nIf public food runs out, some of them go without."],
]
const SCHOOL_NAME_W := 92          # art px: "Skilled post bonus" does not fit NAME_W
const SCHOOL_COUNT_MS := 1000      # the people are counted at most this often while the page just stays open
const SCHOOL_NO_JOBS := "Wage jobs are off in this world"
const SCHOOL_NO_CHARTER := "Needs the town charter first"
const NO_TOWN := "You have no town yet"
const NO_CITIZENS := "Citizens are off in this world"
const HIRE_FIRST := 3

var sim_getter: Callable           # () -> the Sim (cit_ui: main.sim)
var chartered: Callable            # () -> bool (cit_ui: main.econ_chartered); unset = an error in debug builds, then never
var _unwired_said := false         # lane econ-tab-fix: the unset-chartered error is pushed once per screen
var root: Control
var panel: PanelContainer
var title: Label
var info: Label
var tabs: HBoxContainer
var phone := false
var page_scroll: ScrollContainer   # phone: the shown page scrolls in here
var page_col: VBoxContainer
var _top: HBoxContainer
var _stack: Control
var _tight := false                # lane gov-phone: a phone held upright (EconPhone.upright); 1024x768 has the phone layout too, not this
var _phone_sig := 0                # the lists the page was last fitted with
var tab_buttons := {}
var pages := {}                    # tab id -> VBoxContainer
var status_label: Label
var current := "laws"
var later_notes := {}              # lane simp-a: page id -> its LaterTabs note (made the first time it has a line)
var polls := 0                     # refreshes while open (tests: 0 while closed)
var sent: Array = []               # commands emitted (tests read it; capped)
# Laws
var law_buttons := {}              # law -> {value: Button}
var law_effects := {}              # law -> Label (what the current value does)
var preset_buttons := {}           # preset id -> Button
var levy_label: Label
var levy_note: Label
var levy_buttons: Array = []       # lane v021-govfix G1: [-5%, +5%] (locked after the charter)
var school_ctl := {}               # lane own-levers: lever -> {"down": Button, "value": Label, "up": Button, "note": Label}
var school_lock: Dictionary = {}   # {"row", "label", "btn", "held"}: who runs them, and Hand back (as page_levers' lock row)
var _school_n := Vector2i.ZERO     # [students, skilled crew] at the last count
var _school_ms := -SCHOOL_COUNT_MS
# Crew
var hire_button: Button
var crew_slots_label: Label
var crew_pay_label: Label
var crew_status: Label
var crew_cost: Label
var crew_hint: Label
var crew_rows: Control
var crew_pay_ctl: Array = []     # lane v021-crewwage: the meal Pay controls (hidden after the charter: money wages)
var pub_head: Label              # lane v021-crewwage: "Running public buildings"
var pub_box: VBoxContainer
var pub_scroll: ScrollContainer   # lane v021-govfix C1: the building rows scroll past PUB_ROWS_MAX rows
var pub_fire_all: Button
var pub_rows := {}               # bid -> {"staff": Label, "down": Button, "up": Button, "fire": Button}
var roster_head: Label
var roster_box: VBoxContainer
var roster_rows := {}              # aid -> where Label (tests read the text)
var roster_go := {}                # aid -> world px Go centres on (refreshed with the rows)
var picker: Control                # the Move picker overlay (hidden = closed)
var picker_title: Label
var picker_now: Label
var picker_box: VBoxContainer
var picker_aid := 0
# Lists (rebuilt on signature change)
var sites_box: VBoxContainer
var prio_box: VBoxContainer
var petitions_box: VBoxContainer
var petitions_note: Label
# Bounties
var bounty_head: Label
var bounty_box: VBoxContainer
var bounty_res_buttons := {}       # res -> Button
var bounty_units_label: Label
var bounty_reward_label: Label
var bounty_post: Button
var bounty_why: Label
var bounty_how: Label
var bounty_form: Array = []        # lane v021-govfix G2: the form's buttons (greyed out after the charter)
var bounty_wait := {}              # lane v021-govfix G2b: a sent post, {tick, ids, text}; the footer says posted only on the sim's row
var bounty_res: int = Defs.Res.LOGS
var bounty_units := 50
var bounty_reward := 3
var stock_box: VBoxContainer
var short_label: Label
var approval_label: Label
var approval_bar: ProgressBar
var econ_open_button: Button
var econ_header_button: Button   # v021-simp-names: "Economy (Y)" in the title row (opens the Economy window)
var econ_note: Label
var _sig := {}
var _open := false
var _since := 0.0
var _crest_api = null

func _init() -> void:
	layer = 8
	root = Control.new()
	root.name = "GovRoot"
	GameTheme.apply(root).rescaled.connect(func(_s): _relayout())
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
	panel.name = "GovPanel"
	panel.theme_type_variation = &"GamePanel"
	GameTheme.set_min(panel, PANEL_ART)
	center.add_child(panel)
	var col := EUI.vbox(panel, 3)
	var top := EUI.hbox(col, 6)
	_top = top
	title = Label.new()
	title.text = "Government"
	title.theme_type_variation = &"PanelTitle"
	title.mouse_filter = Control.MOUSE_FILTER_IGNORE
	top.add_child(title)
	info = EUI.note(top, "")
	info.name = "Info"
	EUI.spacer(top)
	# v021-simp-names: slot 6 / G open this screen in a citizens world, so the Economy window has its own one-press
	# way in: this button and the Y key (ui/cit_ui.gd). Before the charter cit_ui shows the Economy tab's lock note.
	econ_header_button = EUI.button(top, "Economy (Y)", 16)
	econ_header_button.name = "EconHeader"
	econ_header_button.pressed.connect(func(): open_econ.emit())
	EUI.note(top, HINT_CLOSE).name = "CloseHint"
	tabs = EUI.hbox(col, 2)
	tabs.name = "Tabs"
	for t in TABS:
		var b := EUI.button(tabs, String(t[1]), 16)
		b.name = "Tab_" + String(t[0])
		b.toggle_mode = true
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var tid: String = t[0]
		b.pressed.connect(func(): show_tab(tid))
		tab_buttons[tid] = b
	var stack := Control.new()
	stack.name = "Pages"
	stack.mouse_filter = Control.MOUSE_FILTER_IGNORE
	GameTheme.set_min(stack, PAGE_ART)
	col.add_child(stack)
	_stack = stack
	page_scroll = ScrollContainer.new()
	page_scroll.name = "PageScroll"
	page_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	page_scroll.visible = false
	col.add_child(page_scroll)
	NewsRoom.add(panel, page_scroll, [_stack])
	page_col = EUI.vbox(page_scroll, 3)
	page_col.name = "PageCol"
	page_col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	WholeRows.watch_deep(page_col)
	for t in TABS:
		var pg := EUI.vbox(null, 3)
		pg.name = "Page_" + String(t[0])
		pg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		pg.visible = false
		stack.add_child(pg)
		pages[String(t[0])] = pg
	_build_laws(pages["laws"])
	_build_crew(pages["crew"])
	_build_priorities(pages["priorities"])
	_build_petitions(pages["petitions"])
	_build_bounties(pages["bounties"])
	_build_stock(pages["stock"])
	_build_economy(pages["economy"])
	status_label = EUI.note(col, "")
	status_label.name = "Status"
	status_label.clip_text = true
	root.visible = false
	set_process(false)

## Godot turns processing on at ready for a script with _process: closed screens stay off.
func _ready() -> void:
	set_process(_open)
	get_viewport().size_changed.connect(_relayout)
	_relayout()

# --- Phone layout (nits-2, as the Economy window's) ----------------------------------------------------------------

## The desktop panel, or in a window too narrow for it the pages reflowed to the width in one scroll.
func _relayout() -> void:
	if not root.is_inside_tree() or page_col == null:
		return
	var vp := root.get_viewport().get_visible_rect().size
	var k := float(maxi(GameTheme.ui_scale, 1))
	var want := vp.x >= 320.0 and vp.x / k < PANEL_ART.x + 2.0 * PHONE_MARGIN     # under 320: a test window
	var was := _tight
	_tight = want and EconPhone.upright(root)
	if want != phone:
		_set_phone(want)
	elif phone and _tight != was:
		_set_phone(false)         # the thumb sizes go with the narrow window
		_set_phone(true)
	if phone:
		var tall := (vp.y - GameMenuBar.reserve_px(vp)) / k
		GameTheme.set_min(panel, Vector2(vp.x / k - 2.0 * PHONE_MARGIN, minf(tall, maxf(tall * PHONE_TALL, PANEL_ART.y))))
		fit_phone()
	_fit_picker()

func _set_phone(on: bool) -> void:
	phone = on
	for id in pages:
		var pg: Control = pages[id]
		WholeRows.release(pg)        # the page scrolls now, not the lists in it (or the other way round)
		pg.get_parent().remove_child(pg)
		if on:
			page_col.add_child(pg)
		else:
			EconPhone.restore(pg)
			_stack.add_child(pg)
			pg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_stack.visible = not on
	page_scroll.visible = on
	if not on:
		for c: Control in [_top, tabs, status_label]:
			EconPhone.restore(c)
		GameTheme.set_min(panel, PANEL_ART)

## Room for a page across, screen px.
func phone_page_w() -> float:
	return panel.custom_minimum_size.x - panel.get_theme_stylebox(&"panel").get_minimum_size().x \
		- page_scroll.get_v_scroll_bar().get_combined_minimum_size().x

func fit_phone() -> void:
	_phone_sig = _sig.hash()
	var off := EconPhone.put_off
	var w := phone_page_w()
	if _tight:
		for lever in school_ctl:
			EconPhone.own_line(school_ctl[lever].note, w)
		for bid in pub_rows:
			EconPhone.slim(pub_rows[bid].staff, PUB_COUNT_PHONE)     # - and + stay side by side
	for c: Control in [_top, tabs, status_label, pages[current]]:
		if _tight:
			EconPhone.thumbs(c)
		for i in 4:
			if EconPhone.fit(c, w) == 0:
				break
	if EconPhone.put_off != off:
		_phone_sig = 0            # a row whose button is held folds at the next look after it is let go
	WholeRows.note(page_col)

# --- Open / close ------------------------------------------------------------------------------------------------

func open(_unused = null) -> void:
	_open = true
	root.visible = true
	_since = 0.0
	_sig.clear()
	set_process(true)
	clear_stale_status()
	var s = _sim()
	if UiApi.on(s):
		update_tabs(s)
	if not (tab_buttons[current] as Button).visible:   # a tab that emptied since (families left) opens on Laws
		current = "laws"
	show_tab(current)

func close() -> void:
	if not _open:
		return
	_open = false
	close_picker()
	root.visible = false
	set_process(false)
	closed.emit()

func toggle() -> void:
	if _open:
		close()
	else:
		open()

func is_open() -> bool:
	return _open

func show_tab(id: String) -> void:
	if id != current:
		clear_stale_status()
	current = id
	_school_ms = -SCHOOL_COUNT_MS      # lane own-levers: count the people afresh when the page is opened
	for tid in pages:
		pages[tid].visible = tid == id
		(tab_buttons[tid] as Button).set_pressed_no_signal(tid == id)
	refresh()
	if phone:
		fit_phone()
		page_scroll.scroll_vertical = 0

func _process(delta: float) -> void:
	if not _open:
		return
	_since += delta
	if _since >= POLL_S:
		_since = 0.0
		refresh()

func _sim():
	return sim_getter.call() if sim_getter.is_valid() else null

## Rewrite the header and the shown tab from the sim (labels only on change, lists only on a new signature).
func refresh() -> void:
	if not _open:
		return
	polls += 1
	var s = _sim()
	if NoColony.cover(panel.get_child(0) as Container, s != null and not Contract.has_colony(s), 1, panel, [econ_header_button]):
		_put(info, "")
		return
	if not UiApi.on(s):
		_put(info, off_why(s))
		_refresh_school(s)
		return
	_put(info, info_text(s))
	update_tabs(s)
	if status_label.text.begins_with(CREW_LINE_HEAD):     # the crew status line follows the sim on every tab
		var cr := UiApi.crew(s)
		_set_status(crew_line(int(cr.slots), int(cr.hired), int(cr.pay), int(cr.get("places", -1)), bool(cr.get("money", false))))
	_check_bounty_wait(s)
	match current:
		"laws": _refresh_laws(s)
		"crew": _refresh_crew(s)
		"priorities": _refresh_priorities(s)
		"petitions": _refresh_petitions(s)
		"bounties": _refresh_bounties(s)
		"stock": _refresh_stock(s)
		"economy": _refresh_economy(s)
	if phone and (_sig.hash() != _phone_sig or (pages[current] as Control).get_combined_minimum_size().x > phone_page_w() + 0.5):
		fit_phone()           # a list was rebuilt, or a text grew

## Why this player has no numbers yet ("" = he has them): no town, or a world where the citizens are off. The one place
## that says so: while it answers, nothing on this screen may read cit(s), which is null.
static func off_why(s) -> String:
	if UiApi.on(s):
		return ""
	return NO_TOWN if UiApi.my_colony(s) == null else NO_CITIZENS

## Lane simp-a: does tab `id` have something to show (LATER_TABS only; every other tab always does)?
static func tab_has_content(s, id: String) -> bool:
	match id:
		"priorities":
			return not UiApi.public_sites(s).is_empty() or not UiApi.public_buildings(s).is_empty()
		"bounties":
			return UiApi.bounties_on(s) and (UiApi.family_ids(s).size() > 0 or not UiApi.bounty_rows(s).is_empty())
		"stock":
			return UiApi.family_ids(s).size() > 0
	return true

## The LaterTabs line per shown page: {page id: "Bounties and Stockpile open once families live in the colony."}.
## A hidden tab's line goes on the nearest shown tab before it. Bounties off in this build: no line (it never opens).
static func later_lines(s) -> Dictionary:
	var groups := {}            # page id -> {when: [tab names]}
	var prev := ""
	for t in TABS:
		var id := String(t[0])
		if tab_has_content(s, id):
			prev = id
			continue
		if prev == "" or not LATER_TABS.has(id) or (id == "bounties" and not UiApi.bounties_on(s)):
			continue
		var g: Dictionary = groups.get(prev, {})
		var when := String(LATER_TABS[id])
		var names: Array = g.get(when, [])
		names.append(String(t[1]))
		g[when] = names
		groups[prev] = g
	var out := {}
	for pid in groups:
		var lines: Array = []
		for when in groups[pid]:
			var names: Array = groups[pid][when]
			lines.append("%s %s %s." % [" and ".join(names), "opens" if names.size() == 1 else "open", when])
		out[pid] = "\n".join(lines)
	return out

## Show / hide the LATER_TABS buttons from the sim and write the LaterTabs notes (labels only on change).
## The info line (also read by tests). simp-b 5a: "People N", the top bar's word and number (EUI.people_count), not the
## families' head count (UiApi.people), so the bar, this line and the Overview say one number.
static func info_text(s) -> String:
	return "Day %d   People %d (%d families)   Approval %d" % [int(s.day), EUI.people_count(s), UiApi.family_ids(s).size(),
		UiApi.approval(s)]

func update_tabs(s) -> void:
	for id in LATER_TABS:
		var on := tab_has_content(s, id)
		var b: Button = tab_buttons[id]
		if b.visible != on:
			b.visible = on
	var lines := later_lines(s)
	for pid in pages:
		var t := String(lines.get(pid, ""))
		var n: Label = later_notes.get(pid)
		if n == null:
			if t == "":
				continue
			n = EUI.note(pages[pid], "")
			n.name = "LaterTabs"
			later_notes[pid] = n
		_put(n, t)
		if n.visible != (t != ""):
			n.visible = t != ""

# --- Laws --------------------------------------------------------------------------------------------------------

func _build_laws(pg: VBoxContainer) -> void:
	var list := EUI.scroll(pg)          # more rows than the page is high
	list.name = "LawRows"
	GameTheme.set_sep(list, 2)
	WholeRows.watch(list)
	var pr := EUI.hbox(list, 3)
	EUI.cell(pr, "Quick set", NAME_W)
	for p in PRESETS:
		var b := _choice(pr, String(p[1]), BTN_W + 16)
		b.name = "Preset_" + String(p[0])
		b.tooltip_text = preset_line(p[2])
		var laws: Dictionary = p[2]
		b.pressed.connect(func(): _send_preset(laws))
		preset_buttons[String(p[0])] = b
	EUI.note(pr, "the landing laws; change any law below")
	for row in LAW_ROWS:
		var law: String = row[0]
		var applied: bool = UiApi.LAW_APPLIED.get(law, false)
		var h := EUI.hbox(list, 3)
		EUI.cell(h, String(row[1]), NAME_W)
		law_buttons[law] = {}
		for ch in row[2]:
			var b := _choice(h, String(ch[1]), BTN_W)
			b.name = "Law_%s_%s" % [law, str(ch[0])]
			var v = ch[0]
			b.pressed.connect(func(): _send_law(law, v))
			b.disabled = not applied
			if not applied:
				b.tooltip_text = "Coming: the colony does not apply this law yet"
			law_buttons[law][str(v)] = b
		if not applied:
			var c := EUI.label(h, "Coming")
			c.name = "Coming_" + law
			c.add_theme_color_override(&"font_color", WARN)
		EUI.note(h, String(row[3]))
		var eh := EUI.hbox(list, 3)
		EUI.cell(eh, "", NAME_W)
		var ef := EUI.note(eh, "")
		ef.name = "LawEffect_" + law
		ef.clip_text = true                       # never wider than the page, whatever the font
		ef.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		ef.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		ef.mouse_filter = Control.MOUSE_FILTER_PASS
		law_effects[law] = ef
	var lv := EUI.hbox(list, 3)
	EUI.cell(lv, "Levy", NAME_W)
	var minus := EUI.button(lv, "-5%")
	minus.name = "LevyDown"
	minus.pressed.connect(func(): _step_levy(-LEVY_STEP))
	levy_buttons.append(minus)
	levy_label = EUI.cell(lv, "", 34, true)
	levy_label.name = "LevyValue"
	var plus := EUI.button(lv, "+5%")
	plus.name = "LevyUp"
	plus.pressed.connect(func(): _step_levy(LEVY_STEP))
	levy_buttons.append(plus)
	levy_note = EUI.note(lv, "")
	levy_note.name = "LevyNote"
	levy_note.mouse_filter = Control.MOUSE_FILTER_PASS
	_build_school(list)
	var im := EUI.hbox(list, 3)
	EUI.cell(im, "Immigration", NAME_W)
	law_buttons["immigration"] = {}
	for ch in IMMIGRATION:
		var b := _choice(im, String(ch[1]), BTN_W)
		b.name = "Imm_" + String(ch[0])
		var v: String = ch[0]
		b.pressed.connect(func(): _send({"type": "set_immigration_policy", "policy": v}, "Immigration: " + v))
		law_buttons["immigration"][v] = b
	EUI.note(im, "Who may settle here")

## Lane v021-govfix G1: after the charter the sim refuses these laws (citizens._charter_refusal): the economy runs
## them. Their buttons grey out and their effect line (the levy: its note) says why, in the rows the page already
## has; Quick set leaves them as they are.
const CHARTER_LAWS := ["rations", "levy", "shelter_grant"]
const CHARTER_EFFECT := {
	"rations": ["Charter: the economy feeds people now (Economy, Taxes & levers)",
		"The town has a charter: rations are over. Set the unemployment benefit in Economy, Taxes & levers."],
	"shelter_grant": ["Charter: the economy builds homes now (Economy, Taxes & levers)",
		"The town has a charter: the shelter grant is over. Subsidise housing in Economy, Taxes & levers."],
	"levy": ["Charter: set tax rates in Economy, Taxes & levers",
		"The town has a charter: the levy is over. The economy collects taxes: set the rates in Economy, Taxes & levers."],
}
const CHARTER_LAW_TIP := "The town has a charter: the economy runs this now (Economy, Taxes & levers)"

## True while the town has a charter (the money economy runs); false when unwired.
func _is_chartered() -> bool:
	return chartered.is_valid() and bool(chartered.call())

## Whether the sim refuses this law now (lane v021-govfix G1; also read by tests).
static func law_locked(law: String, is_chartered: bool) -> bool:
	return is_chartered and law in CHARTER_LAWS

func _refresh_laws(s) -> void:
	var laws := UiApi.laws(s)
	var ch := _is_chartered()
	for b: Button in levy_buttons:
		b.disabled = ch
		b.tooltip_text = CHARTER_LAW_TIP if ch else ""
	for law in law_buttons:
		if law != "immigration":
			var applied: bool = UiApi.LAW_APPLIED.get(law, false)
			var locked := law_locked(String(law), ch)
			for v in law_buttons[law]:
				var lb: Button = law_buttons[law][v]
				lb.disabled = not applied or locked
				lb.tooltip_text = CHARTER_LAW_TIP if locked else ("" if applied else "Coming: the colony does not apply this law yet")
		var cur := ""
		if law == "immigration":
			var fam = Contract.families(s) if "families" in s else null
			cur = String(fam.policy) if fam != null else ""
		else:
			cur = str(laws.get(law, ""))
		for v in law_buttons[law]:
			var b: Button = law_buttons[law][v]
			b.set_pressed_no_signal(v == cur)
		if law_effects.has(law):
			var ef: Label = law_effects[law]
			if law_locked(String(law), ch):
				_put(ef, String(CHARTER_EFFECT[law][0]))
				ef.tooltip_text = String(CHARTER_EFFECT[law][1])
			else:
				_put(ef, law_effect(law, cur))
				ef.tooltip_text = law_effect_tip(law, cur)
	for p in PRESETS:
		var on := true
		var want: Dictionary = p[2]
		for k in want:
			if not law_locked(String(k), ch) and str(laws.get(k, "")) != str(want[k]):
				on = false
		(preset_buttons[String(p[0])] as Button).set_pressed_no_signal(on)
	var levy: int = int(laws.get("levy", 0))
	_put(levy_label, EUI.pct(levy))
	if ch:
		_put(levy_note, String(CHARTER_EFFECT.levy[0]))
		levy_note.tooltip_text = String(CHARTER_EFFECT.levy[1])
	else:
		_put(levy_note, "of every family deposit goes public" + ("; over 30% lowers approval" if levy > DC.LEVY_UNPOPULAR
			else ""))
		levy_note.tooltip_text = ""
	_refresh_school(s)

## What a law's current value does, in one plain line ("" = unknown value). Numbers come from the sim's tables
## (DC.WORK_DAY_PCT) and gov.update_approval (long -10, short +5).
static func law_effect(law: String, v) -> String:
	var vs := str(v)
	match law:
		"rations":
			return ("%s: %s" % [law_label(law, vs), RATION_WORDS[vs]]) if RATION_WORDS.has(vs) else ""
		"shelter_grant":
			return ("%s: %s" % [law_label(law, vs), GRANT_WORDS[int(vs)]]) if vs.is_valid_int() and GRANT_WORDS.has(int(vs)) else ""
		"work_day":
			var i: int = DC.WORK_DAYS.find(vs)
			if i < 0:
				return ""
			var t := "%s: %d%% work output" % [law_label(law, vs), int(DC.WORK_DAY_PCT[i])]
			if vs == "long":
				t += ", families like it less (approval -10)"
			elif vs == "short":
				t += ", families like it more (approval +5)"
			return t
		"night_work":
			if vs == "home":
				return "Home at dusk: everyone stops work and shelters at nightfall"
			if vs == "fires":
				return "By the fires: workplaces near a campfire keep working at night; out of the light it is cold"
	return ""

## The longer hover text under a law's effect line.
static func law_effect_tip(law: String, v) -> String:
	match law:
		"work_day":
			return "Short 85%, Normal 100%, Long 115% of the usual work output. Long days lower approval, short days raise it."
		"night_work":
			if str(v) == "fires":
				return ("A worker whose workplace is in a campfire's warmth keeps working through the night (never in a storm).\n"
					+ "Anyone who walks out of the light meets the night cold: it slows them, and on Chill and Hard it hurts.")
			return "Everyone goes home and shelters at dusk. Choose By the fires to keep work going in campfire light."
	return ""

## The button label of one law value ("long" -> "Long"), or the value itself.
static func law_label(law: String, vs: String) -> String:
	for row in LAW_ROWS:
		if String(row[0]) == law:
			for ch in row[2]:
				if str(ch[0]) == vs:
					return String(ch[1])
	return vs

func _send_law(law: String, v) -> void:
	_send({"type": "cit_law", "name": law, "value": v}, "Law: %s = %s" % [law, str(v)])

func _send_preset(laws: Dictionary) -> void:
	var ch := _is_chartered()
	var open := {}
	for k in laws:
		if not law_locked(String(k), ch):    # lane v021-govfix G1: the economy runs these after the charter
			open[k] = laws[k]
	for cmd in preset_commands(open):
		_send(cmd, "")
	_set_status("Landing laws sent" if open.size() == laws.size() else "Landing laws sent (rations, levy and shelter grant stay with the economy)")

## The cit_law commands (no tick yet) that set a preset's laws; with `current` (the sim's laws) only the laws that
## differ, so picking what is already in force sends nothing.
static func preset_commands(laws: Dictionary, current: Dictionary = {}) -> Array:
	var out: Array = []
	for k in laws:
		if current.is_empty() or str(current.get(k, "")) != str(laws[k]):
			out.append({"type": "cit_law", "name": k, "value": laws[k]})
	return out

## What a preset means for families, in one plain line built from its law values: rations, levy, shelter grant.
static func preset_line(laws: Dictionary) -> String:
	var parts: Array = []
	if laws.has("rations"):
		parts.append(String(RATION_WORDS.get(str(laws["rations"]), "rations: " + str(laws["rations"]))))
	if laws.has("levy"):
		parts.append("%s of what families store goes public" % EUI.pct(int(laws["levy"])))
	if laws.has("shelter_grant"):
		parts.append(String(GRANT_WORDS.get(int(laws["shelter_grant"]), "")))
	var t := "; ".join(parts.filter(func(x): return x != ""))
	return (t.left(1).to_upper() + t.substr(1) + ".") if t != "" else ""

## The preset row with this id, or [] (unknown id).
static func preset(id: String) -> Array:
	for p in PRESETS:
		if String(p[0]) == id:
			return p
	return []

func _step_levy(d: int) -> void:
	var s = _sim()
	if not UiApi.on(s) or law_locked("levy", _is_chartered()):
		return
	var v := clampi(int(UiApi.laws(s).get("levy", 0)) + d, 0, DC.LEVY_MAX)
	_send_law("levy", v)

# --- Study grant + skilled post bonus (lane own-levers) ------------------------------------------------------------

## A stepper each, under one brass "Run by ..." line with Hand back while an Education minister runs them (the same
## control as the overruled levers of Economy, Taxes & levers: ui/econ/page_levers.gd _lock_row).
func _build_school(pg: VBoxContainer) -> void:
	var lr := EUI.hbox(pg, 3)
	var pc := PanelContainer.new()
	pc.name = "Lock_school"
	pc.theme_type_variation = &"SlotSelected"
	pc.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	pc.mouse_filter = Control.MOUSE_FILTER_PASS
	lr.add_child(pc)
	var hb := EUI.button(lr, "Hand back", 15)
	hb.name = "HandBack_school"
	hb.pressed.connect(_hand_back_school)
	school_lock = {"row": lr, "pc": pc, "label": EUI.cell(pc, "", 40), "btn": hb, "held": []}
	lr.visible = false
	hb.visible = false
	for row in SCHOOL_ROWS:
		var lever: String = row[0]
		var h := EUI.hbox(pg, 3)
		var nm := EUI.cell(h, String(row[1]), SCHOOL_NAME_W)
		nm.mouse_filter = Control.MOUSE_FILTER_PASS
		nm.tooltip_text = String(row[4])
		var dn := EUI.button(h, " - ")
		dn.name = "SchoolDown_" + lever
		dn.pressed.connect(func(): _step_school(lever, -1))
		var v := EUI.cell(h, "", 40, true)
		v.name = "SchoolValue_" + lever
		var up := EUI.button(h, " + ")
		up.name = "SchoolUp_" + lever
		up.pressed.connect(func(): _step_school(lever, 1))
		var n := EUI.note(h, "")
		n.name = "SchoolNote_" + lever
		n.clip_text = true
		n.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		n.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		n.mouse_filter = Control.MOUSE_FILTER_PASS
		school_ctl[lever] = {"down": dn, "value": v, "up": up, "note": n}

## Why the two levers cannot be used now ("" = they can): no numbers yet (off_why), or one of the two reasons for which
## the sim refuses econ_set_school.
func school_why(s) -> String:
	var off := off_why(s)
	if off != "":
		return off
	if not bool(UiApi.cit(s).jobs_on):
		return SCHOOL_NO_JOBS
	return "" if _is_chartered() and _officials(s) != null else SCHOOL_NO_CHARTER

static func _officials(s):
	var c = Contract.colony(s)
	var e = c.econ if c != null else null
	return e.officials if e != null else null

static func school_value(s, lever: String) -> int:
	return 0 if off_why(s) != "" else int(UiApi.cit(s).gov.get(lever))

## [students, skilled crew] the two levers would pay today: the same people, by the same rule, as gov._pay_jobs_laws.
static func school_people(cit) -> Vector2i:
	var n := Vector2i.ZERO
	for aid in cit.host.cit_agent_ids():
		if int(cit.host.cit_agent(int(aid)).get("job", 0)) == DC.Job.STUDY and cit.household_of(int(aid)) > 0:
			n.x += 1
	for aid in cit.crew_ids():
		var bid := int(cit.host.cit_agent(int(aid)).get("b", 0))
		if bid > 0 and int(DC.qual_of_kind(cit.jobs.kind_of(cit, bid))[3]) != DC.QM_NONE and cit.household_of(int(aid)) > 0:
			n.y += 1
	return n

static func school_meals(n: int) -> String:
	return "%d %s" % [n, "meal" if n == 1 else "meals"]

## "Meals a day for each student. Today: 14 students x 2 = 28 meals"
static func school_line(row: Array, meals: int, people: int) -> String:
	return "%s Today: %s %s x %d = %s %s" % [row[2], EUI.num(people), row[3][0 if people == 1 else 1], meals,
		EUI.num(people * meals), "meal" if people * meals == 1 else "meals"]

func _refresh_school(s) -> void:
	var why := school_why(s)
	var now := Time.get_ticks_msec()
	if why == "" and now - _school_ms >= SCHOOL_COUNT_MS:
		_school_ms = now
		_school_n = school_people(UiApi.cit(s))
	for i in SCHOOL_ROWS.size():
		var row: Array = SCHOOL_ROWS[i]
		var ctl: Dictionary = school_ctl[String(row[0])]
		var v := school_value(s, String(row[0]))
		_put(ctl.value, school_meals(v))
		(ctl.down as Button).disabled = why != "" or v <= 0
		(ctl.up as Button).disabled = why != "" or v >= CE.SCHOOL_LEVER_MAX
		(ctl.down as Button).tooltip_text = why
		(ctl.up as Button).tooltip_text = why
		_put(ctl.note, why if why != "" else school_line(row, v, _school_n[i]))
		(ctl.note as Label).tooltip_text = String(row[4]) if why == "" else why
	_refresh_school_lock(s, why == "")

func _refresh_school_lock(s, usable: bool) -> void:
	var lk := school_lock
	var off = _officials(s) if usable else null
	var r := DE.ROLE_IDS.find("education")
	var run: bool = off != null and off.filled(r)
	(lk.row as Control).visible = run
	lk.held = []
	if not run:
		(lk.btn as Control).visible = false
		return
	var style := EUI.style_text(String(off.style_name(r, off._style(r))))
	var t := "Run by %s, %s%s" % [off.official_name(r), EUI.role_name(r), (" (%s)" % style) if style != "" else ""]
	var mine: Array = []
	for row in SCHOOL_ROWS:
		var k := "school:" + String(row[0])
		if off.is_held(r, k):
			lk.held.append(k)
			mine.append(String(row[1]).to_lower())
	# In a small window the row wraps (or runs off the right side): there the button and what it is about come first.
	var narrow: bool = PANEL_ART.x * GameTheme.ui_scale > root.size.x
	EconPhone.parts(lk.row).move_child(lk.btn, 0 if narrow else 1)     # a phone page may have wrapped the row
	if not mine.is_empty():
		var set_by := "Set by you: " + ", ".join(mine)
		t = set_by + "   " + t if narrow else t + "   " + set_by
	_put(lk.label, t)
	(lk.pc as Control).tooltip_text = t + "\nThe buttons still work: a press overrules the minister, who stays on. What you set stays yours until you hand it back."
	(lk.btn as Control).visible = not mine.is_empty()
	(lk.btn as Button).tooltip_text = "Give %s back to the %s." % [", ".join(mine), EUI.role_name(r).to_lower()]

## One press = one command with the value the row shows next.
func _step_school(lever: String, d: int) -> void:
	var s = _sim()
	if not UiApi.on(s) or school_why(s) != "":
		return
	var cur := school_value(s, lever)
	var v := clampi(cur + d, 0, CE.SCHOOL_LEVER_MAX)
	if v == cur:
		return
	var what := ""
	for row in SCHOOL_ROWS:
		if String(row[0]) == lever:
			what = "%s: %s a day" % [row[1], school_meals(v)]
	var off = _officials(s)
	var r := DE.ROLE_IDS.find("education")
	if not _tight and off.filled(r) and not off.is_held(r, "school:" + lever):     # on a phone the row right above says it
		var who: String = off.official_name(r)
		what = "You overruled %s (%s). %s stays on." % [who, EUI.role_name(r).to_lower(), OF.pronoun_of(who)]
	_send(CE.set_school(int(s.tick), lever, v), what)

func _hand_back_school() -> void:
	var s = _sim()
	if not UiApi.on(s):
		return
	for k in school_lock.held:
		_send(CE.hand_back(int(s.tick), "education", String(k)), "Handed back to the %s." % EUI.role_name(DE.ROLE_IDS.find("education")).to_lower())

# --- Works crew --------------------------------------------------------------------------------------------------

func _build_crew(pg: VBoxContainer) -> void:
	EUI.heading(pg, "Works crew")
	EUI.label(pg, "The crew builds and runs public works and takes your orders in Command mode.")
	hire_button = EUI.button(pg, "Hire a works crew of %d" % HIRE_FIRST, 20)
	hire_button.name = "HireCrew"
	hire_button.pressed.connect(func(): _send_crew(HIRE_FIRST, -1))
	crew_rows = EUI.hbox(pg, 3)
	var r1: HBoxContainer = crew_rows
	var pl := EUI.cell(r1, "Places", 34)
	pl.name = "CrewPlacesHead"
	pl.tooltip_text = PLACES_TIP
	pl.mouse_filter = Control.MOUSE_FILTER_PASS
	var dn := EUI.button(r1, " - ")
	dn.name = "CrewDown"
	dn.pressed.connect(func(): _step_crew(-1, 0))
	crew_slots_label = EUI.cell(r1, "", 24, true)
	crew_slots_label.name = "CrewSlots"
	var up := EUI.button(r1, " + ")
	up.name = "CrewUp"
	up.pressed.connect(func(): _step_crew(1, 0))
	var up5 := EUI.button(r1, "+5")
	up5.name = "CrewUp5"
	up5.pressed.connect(func(): _step_crew(5, 0))
	EUI.cell(r1, "", 3)            # the same 3 px gap the Places group uses (was 12)
	var ph := EUI.cell(r1, "Pay", 22)
	ph.name = "CrewPayHead"
	var pdn := EUI.button(r1, " - ")
	pdn.name = "PayDown"
	pdn.pressed.connect(func(): _step_crew(0, -1))
	crew_pay_label = EUI.cell(r1, "", 96, true)
	crew_pay_label.name = "CrewPay"
	var pup := EUI.button(r1, " + ")
	pup.name = "PayUp"
	pup.pressed.connect(func(): _step_crew(0, 1))
	crew_pay_ctl = [ph, pdn, crew_pay_label, pup]
	EUI.cell(r1, "", 14)           # set apart: Fire all ends the row, away from the steppers
	var fire := EUI.button(r1, "Fire all")
	fire.name = "CrewFireAll"
	fire.tooltip_text = "Set the places you pay for to 0 (public buildings keep their own jobs)"
	fire.pressed.connect(func(): _crew_fire_all(fire))
	crew_status = EUI.label(pg, "")
	crew_status.name = "CrewStatus"
	crew_status.tooltip_text = "Adults volunteer when the pay is worth more to their family than their best other work."
	crew_status.mouse_filter = Control.MOUSE_FILTER_PASS
	crew_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART   # the public-buildings sentence is long
	GameTheme.set_min(crew_status, Vector2(PAGE_ART.x - 8, 0))
	crew_cost = EUI.note(pg, "")
	crew_cost.name = "CrewCost"
	crew_hint = EUI.label(pg, "")
	crew_hint.name = "CrewHint"
	crew_hint.add_theme_color_override(&"font_color", WARN)
	crew_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	GameTheme.set_min(crew_hint, Vector2(PAGE_ART.x - 8, 0))
	_build_pub_staff(pg)
	_build_roster(pg)

const PLACES_TIP := "The places you set here. Public buildings add their own places on top while the public food can pay them."
const PLACES_TIP_MONEY := "The places you set here. Public buildings add their own places on top (Running public buildings, below); the treasury pays them all the public wage."
const CREW_STAYS := "this town has its charter but no wage jobs, so nobody leaves the crew."
const PLACES_TIP_STAYS := "The places you set here. Public buildings add their own places on top while the public food can pay them. More places hire right away. Fewer places send nobody home: " + CREW_STAYS

## A chartered town without wage jobs: its families no longer review (citizens._step_chartered) and no sunrise sets
## the crew (_charter_crew_day needs the jobs), so fewer places send nobody home (more places do hire, in cit_crew).
static func crew_stays(s) -> bool:
	var c = UiApi.cit(s)
	return c != null and bool(c.chartered) and not bool(c.crew_money())

## The Works crew status line (also read by tests). places = UiApi.crew().places (citizens.crew_places): the slots
## you set, or more while public buildings add their own jobs.
## stays (lane ui-left: a chartered town without wage jobs, crew_stays): nobody leaves there, so say it.
## money (lane v021-crewwage: a chartered town with the jobs economy, UiApi.crew().money): the extra leave at the
## next sunrise (citizens._charter_crew_day), paid one last day; before the charter at their family's next review.
static func crew_status_text(slots: int, places: int, hired: int, money := false, stays := false) -> String:
	places = maxi(places, slots)
	if hired > places:   # citizens._crew_trim: the extra leave first-come at their family's review
		var extra := " (%d you set, plus %d in public buildings)" % [slots, places - slots] if places > slots else ""
		var when := "at sunrise, paid one last day" if money else "at their family's next review"
		if stays:
			return "Hired: %d, more than the %d place%s%s. The extra %d stay: %s" % [hired, places,
				"" if places == 1 else "s", extra, hired - places, CREW_STAYS]
		return "Hired: %d, more than the %d place%s%s. The extra %d leave %s." % [hired,
			places, "" if places == 1 else "s", extra, hired - places, when]
	if places > slots:
		return "Hired: %d of %d places: the %d you set, plus %d job%s in public buildings." % [hired, places, slots,
			places - slots, "" if places - slots == 1 else "s"]
	return "Hired: %d of %d place%s filled" % [hired, slots, "" if slots == 1 else "s"]

## The hint shown when public works wait (also read by tests): "" = nothing to say.
## Lane v021-govfix F1/C4: the real cause first: with no public food (or less than one member's day of pay) nobody
## can be paid, so nobody volunteers, whatever the pay is set to.
static func crew_hint_text(slots: int, hired: int, sites: int, pay_need: int, food: int, pay := 1) -> String:
	if sites > 0 and slots == 0:
		return "%d public site%s waiting and no works crew: only the hero can build %s. Hire a crew above." % [
			sites, "" if sites == 1 else "s", "it" if sites == 1 else "them"]
	if slots > 0 and hired == 0:
		if food <= 0:
			return "Public food is empty, so nobody volunteers. Bring food in yourself or set a levy."
		if food < pay:
			return "Public food holds %d meal%s, less than one day's pay of %d: nobody can be paid, so nobody volunteers." % [
				food, "" if food == 1 else "s", pay]
		return "No volunteers yet. Families decide about every 2 game minutes; raise the pay if the places stay empty."
	if pay_need > food:
		if food <= 0:
			return "Public food is empty: nobody on the crew can be paid at sunrise."
		return "The public stock holds %d food: not enough to pay the whole crew at sunrise." % food
	return ""

## Lane v021-govfix F1/C4: after the charter, why places stay empty (also read by tests): the crew takes on only adults
## with no job, and only at sunrise (citizens._charter_crew_day), while companies hire idle adults all day.
static func crew_empty_text(places: int, hired: int, idle: int) -> String:
	if hired >= places:
		return ""
	var n := places - hired
	return ("%d place%s empty: the crew hires only at sunrise, and only adults with no job, while companies hire idle " +
		"adults all day (%d idle now).") % [n, "" if n == 1 else "s", idle]

## Lane v021-crewwage: the Works crew money line after the charter (also read by tests). cls = [[workers, wage]]
## per work class (UiApi.crew().cls: the state's headcount at its public wage), fmt = the economy's money format.
## The total is exactly the economy's public wage bill a day (government.day_payroll_tax: workers x pub_wage).
static func crew_money_text(hired: int, cls: Array, fmt: Callable) -> String:
	var parts: PackedStringArray = []
	var total := 0
	var jobs := 0
	for i in cls.size():
		var w := int(cls[i][0])
		var p := int(cls[i][1])
		total += w * p
		jobs += w
		if w > 0:
			parts.append("%d %s job%s at %s" % [w, CLS_WORD[i] if i < CLS_WORD.size() else "other", "" if w == 1 else "s", fmt.call(p)])
	# lane nits-1224 (look-1223 #21): the people first, then the sum: "4 people fill 20 public jobs. Pay: 17 labour jobs at
	# 12.00 TRF + 3 skilled jobs at 21.60 TRF = 268.80 TRF a day."
	var who := "1 person" if hired == 1 else "%d people" % hired
	if parts.is_empty():
		return "%s on the crew, no public jobs filled. Pay = %s a day." % [who, fmt.call(total)]
	return "%s fill%s %d public job%s. Pay: %s = %s a day." % [who, "s" if hired == 1 else "", jobs, "" if jobs == 1 else "s",
		" + ".join(parts), fmt.call(total)]

## Lane v021-govfix C2: the money note turns red only when the treasury cannot pay the day's public wage bill.
static func crew_money_short(treasury: int, bill: int) -> bool:
	return bill > 0 and treasury < bill

const CLS_WORD := ["labour", "skilled", "professional"]

## Lane v021-crewwage: the line under the money line: the public jobs, the treasury, and anyone leaving at sunrise.
static func crew_money_note(posts: int, heads: int, treasury: String, leaving: int, scale: int) -> String:
	var t := "One person does the work of %d public jobs. The town has %d public job%s and %d %s filled. The treasury holds %s." % [
		scale, posts, "" if posts == 1 else "s", heads, "is" if heads == 1 else "are", treasury]
	if leaving > 0:
		t += " %d leaving at sunrise, paid one last day." % leaving
	return t

func _refresh_crew(s) -> void:
	var cr := UiApi.crew(s)
	var slots: int = int(cr.slots)
	var hired: int = int(cr.hired)
	var pay: int = int(cr.pay)
	var money := bool(cr.get("money", false))
	hire_button.visible = slots == 0 and hired == 0   # lane v021-crewwage item 9: never while anyone is on the crew
	_put(crew_slots_label, str(slots))
	_put(crew_pay_label, "%d meal%s a day" % [pay, "" if pay == 1 else "s"])
	for ctl in crew_pay_ctl:
		if ctl.visible == money:
			ctl.visible = not money
	var ph: Control = crew_rows.find_child("CrewPlacesHead", false, false)
	if ph != null:
		ph.tooltip_text = PLACES_TIP_MONEY if money else (PLACES_TIP_STAYS if crew_stays(s) else PLACES_TIP)
	_put(crew_status, crew_status_text(slots, int(cr.get("places", slots)), hired, money, crew_stays(s)))
	_refresh_pub_staff(s, money)
	if money:
		if cr.has("fmt"):
			var fmt: Callable = cr.fmt
			_put(crew_cost, crew_money_text(hired, cr.cls, fmt))
			var note := crew_money_note(int(cr.posts), int(cr.heads), fmt.call(int(cr.treasury)), int(cr.leaving),
				HostColony.ECON_SCALE)
			var short := crew_money_short(int(cr.treasury), int(cr.get("bill", 0)))
			if short:
				note += " Not enough for today's wage bill of %s." % fmt.call(int(cr.bill))
			var empty := crew_empty_text(int(cr.get("places", slots)), hired, _idle_adults(s))
			if empty != "":
				note += " " + empty
			_put(crew_hint, note)
			_hint_warn(short)
		else:
			_put(crew_cost, "Paid the public wage from the treasury once the economy runs.")
			_put(crew_hint, "")
		crew_hint.visible = crew_hint.text != ""
		_refresh_roster(s)
		return
	var food := 0
	var cit = Contract.colony(s).cit
	for r in Defs.FOOD_EAT_ORDER:
		food += cit.public_stock(r)
	var need := hired * pay
	_put(crew_cost, "Paid at sunrise from public food: %d x %d = %d meals a day (public food now %d)." % [hired, pay,
		need, food])
	var t := crew_hint_text(slots, hired, UiApi.public_sites(s).size(), need, food, pay)
	_put(crew_hint, t)
	_hint_warn(true)
	crew_hint.visible = t != ""
	_refresh_roster(s)

## Lane v021-govfix C2: the hint in red (a warning) or the normal text colour (the after-charter money note).
func _hint_warn(on: bool) -> void:
	if on:
		crew_hint.add_theme_color_override(&"font_color", WARN)
	else:
		crew_hint.remove_theme_color_override(&"font_color")

## Lane v021-govfix F1/C4: adults the state could hire onto the crew right now (read-only; host_colony.cit_idle_adults).
static func _idle_adults(s) -> int:
	var col = Contract.colony(s)
	var cit = col.cit if col != null else null
	if cit == null or cit.host == null or not cit.host.has_method("cit_idle_adults"):
		return 0
	return cit.host.cit_idle_adults().size()

# --- Running public buildings (lane v021-crewwage) ----------------------------------------------------------------
## Owen 12-11: "an easy way to fire the people that manage buildings through the menus ... maybe not just fire all".
## One row per finished public building with jobs: its name, staff "n of cap" (or "Stopped: no staff"), - / + (the
## count kept there) and Fire staff (count 0: the building stops; Restart sets it back to the cap); "Fire all building
## staff" under the list. Every press is the cit_staff command (the building panel's own), never a UI-only change.
## The places on the Places row include these counts (citizens.crew_places), so firing them shrinks the crew.

const PUB_HEAD := "Running public buildings"
const PUB_STOPPED := "Stopped: no staff"
const PUB_NO_PLACES := "No places now"      # rock-path: a quarry with no rock to cut: nobody is hired for it
const PUB_NO_ROCK := "No rock left that the crew can reach."   # cross-fix c7: why, while its staff is still there
const PUB_FIRE_ALL := "Fire all building staff"
const PUB_ROWS_MAX := 3    # lane v021-govfix C1: building rows shown before the list scrolls
const PUB_COUNT_PHONE := 92.0      # lane gov-phone: the count's width on a phone held upright (110 on the desktop)
const PUB_ROW_H := 16      # art px: a 15 px button row + the 1 px gap

func _build_pub_staff(pg: VBoxContainer) -> void:
	# lane v021-govfix C1: "Fire all building staff" sits on the heading's row and the rows scroll past PUB_ROWS_MAX,
	# so the page never grows over the status footer (1280x720 and 1920x1080).
	var hr := EUI.hbox(pg, 6)
	hr.name = "PubHeadRow"
	pub_head = EUI.heading(hr, PUB_HEAD)
	pub_head.name = "PubHead"
	pub_box = EUI.scroll(pg, Vector2(0, PUB_ROW_H))
	WholeRows.watch(pub_box)
	pub_box.name = "PubRows"
	pub_scroll = pub_box.get_parent() as ScrollContainer
	pub_scroll.name = "PubScroll"
	pub_scroll.size_flags_vertical = Control.SIZE_FILL
	pub_fire_all = EUI.button(hr, PUB_FIRE_ALL)
	pub_fire_all.name = "PubFireAll"
	pub_fire_all.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	pub_fire_all.tooltip_text = "Set every public building's staff to 0: they stop, and their staff leave the works crew's places"
	pub_fire_all.pressed.connect(_fire_all_staff)   # simp-b item 8: asks first (_fire_all_staff)

## A row's staff words (also read by tests): "3 of 4", or "Stopped: no staff" when its count is 0.
## Lane v021-govfix C1: the building list's height in art px for n rows (capped at PUB_ROWS_MAX; it scrolls past).
## Lane v021-govfix2: row_h = the drawn row's height + the 1 px gap (themed buttons are taller than their 15 px
## minimum, so a fixed 16 px list let the buttons spill over "Who works where" below).
static func pub_scroll_h(n: int, row_h: int = PUB_ROW_H) -> int:
	return clampi(n, 1, PUB_ROWS_MAX) * maxi(row_h, PUB_ROW_H) - 1

static func pub_staff_text(staff: int, want: int, cap: int) -> String:
	if want <= 0:
		return PUB_STOPPED + (" (%d still there)" % staff if staff > 0 else "")
	if want < cap:
		return "%d of %d (keep %d)" % [staff, cap, want]   # fs-fix-ui 11: a lowered count shows, so + reads right
	return "%d of %d" % [staff, cap]

## Lane rock-path: the words of one row of UiApi.pub_staff. A quarry the town hires nobody for (places 0) says so, so
## the counts in the list add up to the crew's places.
static func pub_row_text(r: Dictionary) -> String:
	if _pub_no_places(r):
		return PUB_NO_PLACES + (" (%d still there)" % int(r.staff) if int(r.staff) > 0 else "")
	return pub_staff_text(int(r.staff), int(r.want), int(r.cap))

static func _pub_no_places(r: Dictionary) -> bool:
	return int(r.want) > 0 and int(r.get("places", r.want)) <= 0

## Cross-fix c7: why the row is short, "" = it is not. A quarry without places says so also while all its staff is there.
static func pub_row_why(r: Dictionary) -> String:
	var why := String(r.get("why", ""))
	if _pub_no_places(r):
		return why if why != "" else PUB_NO_ROCK
	return why if int(r.staff) < int(r.want) else ""

## fs-fix-ui 11 (Owen saw "1 of 2" with + greyed while 14 people idled): + is off only when every place is already
## kept, and its tooltip says so; the short row says why (pub_staff_why: crew busy, nobody qualified, stocked...).
static func pub_up_tip(want: int, cap: int) -> String:
	if want >= cap:
		return "All %d places here are already kept. A short row waits on the works crew: see the note beside it." % cap
	return "Keep one more worker here (%d of %d places kept)" % [want, cap]

## Lane play-fix: the reason as the row shows it: its first sentence, without the building's name (the row has it) and
## with the three degrees as one word, so nothing is cut at 1280x720 / 1920x1080. The hover has the full words.
static func pub_why_face(why: String) -> String:
	var i := why.find(". ")
	var s := why.substr(0, i + 1) if i >= 0 else why
	i = s.find(" needs ")
	if i >= 0:
		s = "Needs " + s.substr(i + 7).replace(" and a ", " + a ")
	return s.replace("a Medicine or Science or Engineering credential", "a degree")

func _refresh_pub_staff(s, _money: bool) -> void:
	var rows := UiApi.pub_staff(s)
	var sig := ""
	for r in rows:
		sig += "%d," % int(r.id)
	if _sig.get("pub", "-") != sig and not EUI.held(pub_box):
		_sig["pub"] = sig
		EUI.clear(pub_box)
		pub_rows.clear()
		for r in rows:
			var bid := int(r.id)
			var h := EUI.hbox(pub_box, 3)
			h.name = "Pub_%d" % bid
			var nl := EUI.cell(h, pub_name(rows, bid), 120)
			nl.name = "PubName_%d" % bid
			var sl := EUI.cell(h, "", 110)
			sl.name = "PubStaff_%d" % bid
			var dn := EUI.button(h, " - ")
			dn.name = "PubDown_%d" % bid
			dn.pressed.connect(func(): _staff_step(bid, -1))
			var up := EUI.button(h, " + ")
			up.name = "PubUp_%d" % bid
			up.pressed.connect(func(): _staff_step(bid, 1))
			var fb := EUI.button(h, "Fire staff")
			fb.name = "PubFire_%d" % bid
			fb.pressed.connect(func(): _staff_fire(bid, fb))
			var wl := EUI.cell(h, "", 40)   # fs-fix-ui 11: why the row is short (the sim's words; full text on hover)
			wl.name = "PubWhy_%d" % bid
			wl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			wl.mouse_filter = Control.MOUSE_FILTER_PASS
			wl.add_theme_color_override(&"font_color", EUI.MUTED)
			pub_rows[bid] = {"name": nl, "staff": sl, "down": dn, "up": up, "fire": fb, "why": wl}
	var any := false
	for r in rows:
		var e: Dictionary = pub_rows.get(int(r.id), {})
		if e.is_empty():
			continue
		var want := int(r.want)
		var none := _pub_no_places(r)
		_put(e.name, pub_name(rows, int(r.id)))   # cross-fix c6: a new level can bring a new name
		_put(e.staff, pub_row_text(r))
		(e.down as Button).disabled = want <= 0 or none
		(e.up as Button).disabled = want >= int(r.cap) or none
		var why := pub_row_why(r)
		(e.up as Button).tooltip_text = why if none else pub_up_tip(want, int(r.cap))
		(e.down as Button).tooltip_text = why if none else ""
		_put(e.why, pub_why_face(why))
		(e.why as Label).tooltip_text = why
		var ft := "Restart" if want <= 0 else "Fire staff"
		if (e.fire as Button).text != ft and not FireConfirm.armed(e.fire):   # an armed button keeps its ask
			(e.fire as Button).text = ft
		any = any or want > 0
	pub_head.visible = not rows.is_empty()
	pub_fire_all.visible = not rows.is_empty()
	(pub_head.get_parent() as Control).visible = not rows.is_empty()
	pub_scroll.visible = not rows.is_empty()
	var row_h := PUB_ROW_H
	if pub_box.get_child_count() > 0:
		var first := pub_box.get_child(0) as Control
		row_h = ceili(first.get_combined_minimum_size().y / float(GameTheme.ui_scale)) + 1
	GameTheme.set_min(pub_scroll, Vector2(0, pub_scroll_h(rows.size(), row_h)))
	pub_fire_all.disabled = not any

func _pub_row(bid: int) -> Dictionary:
	for r in UiApi.pub_staff(_sim()):
		if int(r.id) == bid:
			return r
	return {}

func _send_staff(bid: int, n: int, what := "") -> void:
	if what == "":
		what = pub_staff_line(String(_pub_row(bid).get("name", "Building")), bid, n, int(_pub_row(bid).get("cap", n)))
	_send({"type": "cit_staff", "id": bid, "n": n}, what)

## look-fix: a public building's name in the list; its number only when the town has two of the same kind.
static func pub_name(rows: Array, bid: int) -> String:
	var nm := "Building"
	for r in rows:
		if int(r.id) == bid:
			nm = String(r.name)
	var same := rows.filter(func(r): return String(r.name) == nm).size()
	return "%s #%d" % [nm, bid] if same > 1 else nm

## The bottom status line after a staff press (also read by tests).
static func pub_staff_line(bname: String, bid: int, n: int, cap: int) -> String:
	if n <= 0:
		return "%s #%d: staff fired, it stops until you restart it" % [bname, bid]
	return "%s #%d: staff set to %d of %d" % [bname, bid, n, cap]

func _staff_step(bid: int, d: int) -> void:
	var r := _pub_row(bid)
	if not r.is_empty():
		_send_staff(bid, clampi(int(r.want) + d, 0, int(r.cap)))

## Fire staff (count 0) or, stopped, Restart (count back to the cap). simp-b item 8: firing anyone asks first
## ("Fire 2? Click again"); the second press fires. Restart and an empty building go at once.
func _staff_fire(bid: int, b: Button = null) -> void:
	var r := _pub_row(bid)
	if r.is_empty():
		return
	if int(r.want) > 0 and int(r.staff) > 0 and b != null and not FireConfirm.press(b, FireConfirm.ask(int(r.staff), false)):
		return
	FireConfirm.disarm(b)
	_send_staff(bid, int(r.cap) if int(r.want) <= 0 else 0)

## The people Fire all building staff would fire: the staff of every running public building.
static func pub_fire_all_n(rows: Array) -> int:
	var n := 0
	for r in rows:
		if int(r.want) > 0:
			n += int(r.staff)
	return n

## The people the crew's Fire all would let go: everyone hired on the places you set.
static func crew_fire_all_n(cr: Dictionary) -> int:
	return int(cr.get("hired", 0))

## Works crew Fire all (places 0). simp-b item 8: with anyone hired it asks first ("Fire all 12? Click again").
func _crew_fire_all(b: Button) -> void:
	var s = _sim()
	var n := crew_fire_all_n(UiApi.crew(s)) if UiApi.on(s) else 0
	if n > 0 and not FireConfirm.press(b, FireConfirm.ask(n, true)):
		return
	FireConfirm.disarm(b)
	_send_crew(0, -1)

func _fire_all_staff() -> void:
	var who := pub_fire_all_n(UiApi.pub_staff(_sim()))
	if who > 0 and not FireConfirm.press(pub_fire_all, FireConfirm.ask(who, true)):
		return
	FireConfirm.disarm(pub_fire_all)
	var n := 0
	for r in UiApi.pub_staff(_sim()):
		if int(r.want) > 0:
			_send_staff(int(r.id), 0, "-")
			n += 1
	if n > 0:
		_set_status(pub_fire_all_line(n))

static func pub_fire_all_line(n: int) -> String:
	return "Fired the staff of %d public building%s; they stop until you restart them" % [n, "" if n == 1 else "s"]

# --- Crew roster (lane crew-work): who works where, Go, Move -----------------------------------------------------
## One row per crew member: crest, family, their job and place in words (UiApi.where_text), Go (cit_ui centres Command
## mode on their workplace and selects them) and Move (the picker: a public job with room -> cit_post; an unfinished
## public site -> a build order; a work area -> area_assign; Back to auto -> cit_post bid 0). Rows are rebuilt only
## when the crew changes; the where text is rewritten on change at POLL_S while this tab is open.

func _build_roster(pg: VBoxContainer) -> void:
	roster_head = EUI.heading(pg, "Who works where")
	roster_head.name = "RosterHead"
	roster_box = EUI.scroll(pg, Vector2(0, 24))   # lane v021-govfix C1: was 46; it takes the rest and scrolls
	WholeRows.watch(roster_box)
	roster_box.name = "Roster"
	_build_picker()

func _refresh_roster(s) -> void:
	var rows := UiApi.crew_rows(s)
	roster_head.visible = not rows.is_empty()
	var sig := ""
	for r in rows:
		sig += "%d:%d," % [int(r.aid), int(r.crest)]
	if _sig.get("roster", "") != sig and not EUI.held(roster_box):
		_sig["roster"] = sig
		EUI.clear(roster_box)
		roster_rows.clear()
		for r in rows:
			var aid: int = int(r.aid)
			var h := EUI.hbox(roster_box, 3)
			h.name = "CrewRow_%d" % aid
			_crest(h, int(r.crest))
			EUI.cell(h, "Family %d" % int(r.crest), 56)   # 56: "Family 1xx" fits at 1280 and 1920
			var l := EUI.cell(h, "", 120)
			l.name = "CrewWhere_%d" % aid
			l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			l.mouse_filter = Control.MOUSE_FILTER_PASS
			var go := EUI.button(h, " Go ")
			go.name = "CrewGo_%d" % aid
			go.tooltip_text = "Show where they work (or them, with no job) in Command mode and select them"
			go.pressed.connect(func(): _go(aid))
			var mv := EUI.button(h, "Move")
			mv.name = "CrewMove_%d" % aid
			mv.tooltip_text = "Send them to another public job, a site or a work area"
			mv.pressed.connect(func(): open_picker(aid))
			roster_rows[aid] = l
	roster_go.clear()
	for r in rows:
		var l: Label = roster_rows.get(int(r.aid))
		if l != null:
			_put(l, String(r.text))
			l.tooltip_text = String(r.text)
		roster_go[int(r.aid)] = Vector2(int(r.gx), int(r.gy))
	if picker.visible:
		if not roster_go.has(picker_aid):
			close_picker()           # they left the crew while the picker was open
		else:
			_refresh_picker(s)

func _go(aid: int) -> void:
	if not roster_go.has(aid):
		return
	go_to.emit(aid, roster_go[aid])

func _build_picker() -> void:
	picker = Control.new()
	picker.name = "MovePicker"
	picker.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	picker.mouse_filter = Control.MOUSE_FILTER_STOP
	picker.visible = false
	root.add_child(picker)
	var dim := ColorRect.new()
	dim.color = Color(0.05, 0.03, 0.06, 0.35)
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	dim.mouse_filter = Control.MOUSE_FILTER_STOP
	dim.gui_input.connect(_picker_dim_input)
	picker.add_child(dim)
	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	picker.add_child(center)
	var pp := PanelContainer.new()
	pp.name = "PickerPanel"
	pp.theme_type_variation = &"GamePanel"
	GameTheme.set_min(pp, Vector2(300, 190))
	center.add_child(pp)
	var col := EUI.vbox(pp, 2)
	picker_title = EUI.heading(col, "")
	picker_title.name = "PickerTitle"
	picker_now = EUI.note(col, "")
	picker_now.name = "PickerNow"
	picker_now.clip_text = true
	picker_box = EUI.scroll(col, Vector2(0, 128))
	picker_box.name = "PickerList"
	var bot := EUI.hbox(col, 3)
	var auto := EUI.button(bot, "Back to auto")
	auto.name = "PickAuto"
	auto.tooltip_text = "Let them choose public work themselves again"
	auto.pressed.connect(func(): _pick_auto())
	EUI.spacer(bot)
	var cancel := EUI.button(bot, "Cancel")
	cancel.name = "PickCancel"
	cancel.pressed.connect(close_picker)

func _picker_dim_input(e: InputEvent) -> void:
	if e is InputEventMouseButton and e.pressed:
		close_picker()

## Open the Move picker for one crew member (the roster's Move button; lane bldg-crew: also the building panel's Move,
## with this screen closed: then the picker stands alone on this layer, themed as the screen, till it closes).
func open_picker(aid: int) -> void:
	var s = _sim()
	if not UiApi.on(s):
		return
	_park_picker(not _open)
	picker_aid = aid
	picker.visible = true
	_sig.erase("picker")
	_refresh_picker(s)

## Lane gov-phone: buttons a thumb can press, only in a phone's upright window.
func _fit_picker() -> void:
	if picker_open():
		var pp := picker.find_child("PickerPanel", true, false) as Control
		EconPhone.restore(pp)
		if EconPhone.upright(picker):
			EconPhone.thumbs(pp)

func close_picker() -> void:
	if picker != null:
		picker.visible = false
		_park_picker(false)
	picker_aid = 0

func _park_picker(alone: bool) -> void:
	var p: Node = self if alone else root
	if picker.get_parent() != p:
		picker.reparent(p, false)
		picker.theme = root.theme if alone else null

func picker_open() -> bool:
	return picker != null and picker.visible

func _refresh_picker(s) -> void:
	var a = Contract.colony(s).agent(picker_aid)
	if a == null:
		close_picker()
		return
	var cr := _crest_of(s, a)
	_put(picker_title, "Move a crew member from Family %d" % cr)
	_put(picker_now, "Now: " + UiApi.where_text(UiApi.where(s, a)))
	var op := UiApi.post_options(s, picker_aid)
	var sig := str(picker_aid) + "|"
	for b in op.buildings:
		sig += "b%d:%d:%d:%d:%d," % [int(b.id), int(b.n), int(b.full), int(b.here), int(b.get("ok", true))]
	for st in op.sites:
		sig += "s%d:%d," % [int(st.id), int(st.progress) / maxi(1, int(st.build))]
	for ar in op.areas:
		sig += "a%d:%d:%d," % [int(ar.id), int(ar.left), int(ar.paused)]
	if _sig.get("picker", "") == sig or EUI.held(picker_box):
		return
	_sig["picker"] = sig
	EUI.clear(picker_box)
	EUI.note(picker_box, "Public jobs")
	if op.buildings.is_empty():
		EUI.label(picker_box, "  No finished public buildings with jobs yet")
	for b in op.buildings:
		var t := "%s   %d/%d working" % [_kind_name(String(b.kind)), int(b.n), int(b.cap)]
		if bool(b.here):
			t += "   (works here now)"
		elif bool(b.full):
			t += "   full"
		elif not bool(b.get("ok", true)):
			t += "   not qualified"
		var btn := EUI.button(picker_box, t)
		btn.name = "PickB_%d" % int(b.id)
		btn.alignment = HORIZONTAL_ALIGNMENT_LEFT
		btn.disabled = bool(b.full) or not bool(b.get("ok", true))
		if not bool(b.get("ok", true)):
			btn.tooltip_text = String(b.get("why", ""))   # the sim's own refusal words (host_colony.qual_why)
		var bid: int = int(b.id)
		var kind: String = String(b.kind)
		btn.pressed.connect(func(): _pick_building(bid, kind))
	if not op.sites.is_empty():
		EUI.note(picker_box, "Public sites to build")
	for st in op.sites:
		var pct := int(st.progress) / maxi(1, int(st.build))
		var btn := EUI.button(picker_box, "Build the %s   %d%% done" % [_kind_name(String(st.kind)), pct])
		btn.name = "PickS_%d" % int(st.id)
		btn.alignment = HORIZONTAL_ALIGNMENT_LEFT
		var sx: int = int(st.x)
		var sy: int = int(st.y)
		var kind: String = String(st.kind)
		btn.pressed.connect(func(): _pick_site(sx, sy, kind))
	if not op.areas.is_empty():
		EUI.note(picker_box, "Work areas")
	for ar in op.areas:
		var t := "Work area %d: %s   %d tile%s left" % [int(ar.id), String(ar.kind), int(ar.left),
			"" if int(ar.left) == 1 else "s"]
		if bool(ar.paused):
			t += "   (paused)"
		var btn := EUI.button(picker_box, t)
		btn.name = "PickA_%d" % int(ar.id)
		btn.alignment = HORIZONTAL_ALIGNMENT_LEFT
		var arid: int = int(ar.id)
		btn.pressed.connect(func(): _pick_area(arid))
	_fit_picker()

func _crest_of(s, a) -> int:
	var hid := int(a.get("hh", 0))
	var hh = Contract.colony(s).cit.hh
	return int(hh.crest[hid]) if hh.is_alive(hid) else 0

func _pick_building(bid: int, kind: String) -> void:
	var aid := picker_aid
	close_picker()
	_send({"type": "cit_post", "aid": aid, "bid": bid}, "Sent to work at the %s" % _kind_name(kind))

func _pick_site(x: int, y: int, kind: String) -> void:
	var aid := picker_aid
	close_picker()
	_send({"type": "cit_post", "aid": aid, "bid": 0}, "")     # Move = moved: off any post first (same tick, in order)
	_send(Commands.order(0, "target", [aid], x, y), "Sent to build the %s" % _kind_name(kind))

func _pick_area(area_id: int) -> void:
	var aid := picker_aid
	close_picker()
	_send({"type": "cit_post", "aid": aid, "bid": 0}, "")
	_send(Orders.cmd_edit(0, "area_assign", area_id, 0, [aid]), "Sent to work area %d" % area_id)

func _pick_auto() -> void:
	var aid := picker_aid
	close_picker()
	_send({"type": "cit_post", "aid": aid, "bid": 0}, "Back to choosing their own public work")

func _send_crew(slots: int, pay: int) -> void:
	var s = _sim()
	if not UiApi.on(s):
		return
	var cr := UiApi.crew(s)
	var n := clampi(slots, 0, DC.CREW_SLOTS_MAX)
	var p: int = int(cr.pay) if pay < 0 else clampi(pay, 0, 20)
	var places := maxi(n, int(cr.get("places", n))) if n > 0 and p > 0 else n   # a guess until the next poll rewrites it
	_send({"type": "cit_crew", "slots": n, "pay": p}, crew_line(n, int(cr.hired), p, places, bool(cr.get("money", false))))

const CREW_LINE_HEAD := "Works crew: "
const CREW_LINE_WAGE := "paid the public wage"
## The bottom status line after a crew order; the poll rewrites it from the sim. places (UiApi.crew().places) above
## slots = public buildings adding their own jobs, said the same way as the crew tab's status line. money (chartered,
## jobs on: UiApi.crew().money) = the crew is on the public wage, so the meal count is not said (it pays nothing).
static func crew_line(slots: int, hired: int, pay: int, places: int = -1, money := false) -> String:
	var meals := CREW_LINE_WAGE if money else "%d meal%s a day each" % [pay, "" if pay == 1 else "s"]
	if places > slots:
		return "%s%d places (%d set + %d in public buildings), %d hired, %s" % [CREW_LINE_HEAD, places, slots,
			places - slots, hired, meals]
	return "%s%d place%s, %d hired, %s" % [CREW_LINE_HEAD, slots, "" if slots == 1 else "s", hired, meals]

func _step_crew(d_slots: int, d_pay: int) -> void:
	var s = _sim()
	if not UiApi.on(s):
		return
	var cr := UiApi.crew(s)
	_send_crew(int(cr.slots) + d_slots, int(cr.pay) + d_pay)

# --- Priorities --------------------------------------------------------------------------------------------------

func _build_priorities(pg: VBoxContainer) -> void:
	var row := EUI.hbox(pg, 8)
	row.size_flags_vertical = Control.SIZE_EXPAND_FILL
	var l := EUI.vbox(row, 2)
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	EUI.heading(l, "Public works waiting")
	EUI.note(l, "Built by the works crew and the hero")
	sites_box = EUI.scroll(l, Vector2(0, 150))
	WholeRows.watch(sites_box)
	sites_box.name = "Sites"
	var r := EUI.vbox(row, 2)
	r.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	EUI.heading(r, "Haul priority")
	EUI.note(r, "Haulers serve high-priority public buildings first")
	prio_box = EUI.scroll(r, Vector2(0, 150))
	WholeRows.watch(prio_box)
	prio_box.name = "Prio"

func _refresh_priorities(s) -> void:
	var sites := UiApi.public_sites(s)
	var sig := str(sites)
	if _sig.get("sites", "") != sig:
		_sig["sites"] = sig
		EUI.clear(sites_box)
		if sites.is_empty():
			EUI.note(sites_box, "No public sites waiting. Place public works with Build (1).")
		for d in sites:
			var h := EUI.hbox(sites_box, 4)
			EUI.cell(h, _kind_name(String(d.kind)), 120)
			var b: int = maxi(1, int(d.build))
			EUI.cell(h, "not started" if int(d.progress) == 0 else "%d%% built" % (int(d.progress) / b), 70, true)
	var bl := UiApi.public_buildings(s)
	var tech = Contract.colony(s).tech
	var unlocked: bool = tech.rule_unlocked("work_orders")
	sig = str(bl) + str(unlocked)
	if _sig.get("prio", "") != sig and not EUI.held(prio_box):
		_sig["prio"] = sig
		EUI.clear(prio_box)
		if not unlocked:
			EUI.note(prio_box, "Research %s to set priorities." % tech.name_of("work_orders"))
		if bl.is_empty():
			EUI.note(prio_box, "No public buildings that make or take goods yet.")
		for d in bl:
			var h := EUI.hbox(prio_box, 2)
			EUI.cell(h, _kind_name(String(d.kind)), 96)
			for v in [0, 1, 2]:
				var b := _choice(h, ["Low", "Normal", "High"][v], 40)
				b.set_pressed_no_signal(int(d.prio) == v)
				b.disabled = not unlocked
				var id: int = int(d.id)
				var pv: int = v
				b.pressed.connect(func(): _send(Commands.set_priority(0, id, pv), "Priority sent"))

# --- Petitions ---------------------------------------------------------------------------------------------------

## The petitions note once the town has a charter: the sim refuses grant / decline then, so the page shows no buttons.
const PET_CHARTER := "The town has a charter: families bring their needs to the economy now, not by petition."

func _build_petitions(pg: VBoxContainer) -> void:
	var h := EUI.hbox(pg, 6)
	EUI.heading(h, "Approval")
	approval_bar = EUI.bar(h, 100)
	approval_bar.max_value = 100
	approval_label = EUI.label(h, "")
	approval_label.name = "Approval"
	petitions_note = EUI.note(pg, "Families ask for public works only you can build. Place what they ask for to meet it: their approval rises.")
	petitions_note.name = "PetitionsNote"
	petitions_note.clip_text = true
	petitions_note.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	petitions_note.mouse_filter = Control.MOUSE_FILTER_PASS
	GameTheme.set_min(petitions_note, Vector2(PAGE_ART.x - 8, 0))
	petitions_box = EUI.scroll(pg, Vector2(0, 160))
	WholeRows.watch(petitions_box)
	petitions_box.name = "Petitions"

func _refresh_petitions(s) -> void:
	var a := UiApi.approval(s)
	approval_bar.value = a
	_put(approval_label, "%d of 100" % a)
	var ps := UiApi.petitions(s)
	var ch := _is_chartered()
	var answer := UiApi.petitions_answerable(s) and not ch
	var days: int = int(UiApi.dc("PROMISE_DAYS", 2))
	if ch:
		_put(petitions_note, PET_CHARTER)
	else:
		_put(petitions_note, ("Grant: a public site for it goes down now; build it within %d days. Decline: approval falls." % days)
			if answer else "Families ask for public works only you can build. Place what they ask for to meet it: their approval rises.")
	petitions_note.tooltip_text = petitions_note.text
	var sig := "%s|%s|%d" % [str(ps), str(answer), int(s.day)]
	if _sig.get("pet", "") == sig or EUI.held(petitions_box):
		return
	_sig["pet"] = sig
	EUI.clear(petitions_box)
	if ps.is_empty():
		EUI.note(petitions_box, "No open petitions.")
	for p in ps:
		var crest: int = int(p[0])
		var hid: int = int(p[2])
		var granted: int = int(p[3]) if p.size() > 3 else 0
		var h := EUI.hbox(petitions_box, 4)
		h.name = "Petition_%d" % hid
		_crest(h, crest)
		var l := EUI.label(h, "Family %d asks for %s" % [crest, String(p[1])])
		l.clip_text = true
		l.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		l.mouse_filter = Control.MOUSE_FILTER_PASS
		l.tooltip_text = l.text
		if granted > 0:
			var st := EUI.label(h, granted_text(granted, int(s.day), days))
			st.name = "PetState_%d" % hid
			st.add_theme_color_override(&"font_color", WARN if granted + days - int(s.day) <= 0 else EUI.MUTED)
		elif answer:
			var g := EUI.button(h, "Grant")
			g.name = "PetGrant_%d" % hid
			g.tooltip_text = ("Promise it: the government places it as a public site now (approval +5).\n"
				+ "Built within %d days: approval +10. Not built in time: approval -15 and they ask again." % days)
			g.pressed.connect(func(): _answer_petition(hid, crest, "grant"))
			var d := EUI.button(h, "Decline")
			d.name = "PetDecline_%d" % hid
			d.tooltip_text = "Say no: approval -10, and this family will not ask again for %d days." % int(
				UiApi.dc("DECLINE_QUIET_DAYS", 3))
			d.pressed.connect(func(): _answer_petition(hid, crest, "decline"))

## The state line of a granted petition: days left to build it (granted on game day `granted`, `days` to keep it).
static func granted_text(granted: int, today: int, days: int) -> String:
	var left := granted + days - today
	if left <= 0:
		return "Granted: build it today"
	return "Granted: build it within %d day%s" % [left, "" if left == 1 else "s"]

## Grant or decline a family's petition (`cit_petition`); a refusal comes back as the sim's toast like every command.
func _answer_petition(hid: int, crest: int, answer: String) -> void:
	_send({"type": "cit_petition", "hid": hid, "answer": answer}, ("Granted Family %d's petition" if answer == "grant"
		else "Declined Family %d's petition") % crest)

# --- Bounties (lane gov-laws-ui) ----------------------------------------------------------------------------------
## Public bounties (`cit_bounty`): Owen offers meals from the public food per 10 units of a good; families whose own
## work pays less take it, gather by hand and deliver to the public stock, paid as they deliver. At most BOUNTY_MAX
## open. The form (good, amount, pay) is local until Post; the list is the sim's (UiApi.bounty_rows).

func _build_bounties(pg: VBoxContainer) -> void:
	var how := EUI.note(pg, BOUNTY_HOW)
	how.name = "BountyHow"
	how.clip_text = true
	how.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	how.mouse_filter = Control.MOUSE_FILTER_PASS
	bounty_how = how
	GameTheme.set_min(how, Vector2(PAGE_ART.x - 8, 0))
	bounty_head = EUI.heading(pg, "")
	bounty_head.name = "BountyHead"
	bounty_box = EUI.scroll(pg, Vector2(0, 70))
	WholeRows.watch(bounty_box)
	bounty_box.name = "BountyList"
	EUI.heading(pg, "Post a bounty")
	var gr := EUI.hbox(pg, 3)
	EUI.cell(gr, "Good", NAME_W)
	for g in BOUNTY_GOODS:
		var r: int = int(g[0])
		var b := _choice(gr, String(g[1]), 44)
		b.name = "BountyRes_%d" % r
		b.pressed.connect(func(): _set_bounty_form(r, bounty_units, bounty_reward))
		bounty_res_buttons[r] = b
		bounty_form.append(b)
	var ur := EUI.hbox(pg, 3)
	EUI.cell(ur, "Amount", NAME_W)
	var udn := EUI.button(ur, " - ")
	udn.name = "BountyUnitsDown"
	udn.pressed.connect(func(): _set_bounty_form(bounty_res, bounty_units - BOUNTY_UNITS_STEP, bounty_reward))
	bounty_units_label = EUI.cell(ur, "", 70, true)
	bounty_units_label.name = "BountyUnits"
	var uup := EUI.button(ur, " + ")
	uup.name = "BountyUnitsUp"
	uup.pressed.connect(func(): _set_bounty_form(bounty_res, bounty_units + BOUNTY_UNITS_STEP, bounty_reward))
	var pr := EUI.hbox(pg, 3)
	EUI.cell(pr, "Pay", NAME_W)
	var pdn := EUI.button(pr, " - ")
	pdn.name = "BountyRewardDown"
	pdn.pressed.connect(func(): _set_bounty_form(bounty_res, bounty_units, bounty_reward - 1))
	bounty_reward_label = EUI.cell(pr, "", 130, true)
	bounty_reward_label.name = "BountyReward"
	var pup := EUI.button(pr, " + ")
	pup.name = "BountyRewardUp"
	pup.pressed.connect(func(): _set_bounty_form(bounty_res, bounty_units, bounty_reward + 1))
	var po := EUI.hbox(pg, 6)
	EUI.cell(po, "", NAME_W)
	bounty_post = EUI.button(po, "Post bounty")
	bounty_post.name = "BountyPost"
	bounty_post.pressed.connect(_post_bounty)
	bounty_form.append_array([udn, uup, pdn, pup])
	bounty_why = EUI.note(po, "")
	bounty_why.name = "BountyWhy"
	bounty_why.clip_text = true
	bounty_why.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	bounty_why.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bounty_why.mouse_filter = Control.MOUSE_FILTER_PASS

const BOUNTY_HOW := "Families take a bounty when it pays better than their own work; each delivery is paid from public food."
## Lane v021-govfix G2: after the charter the sim refuses every new bounty (citizens._charter_refusal).
const BOUNTY_CHARTER := "The town has a charter: the economy buys goods now. Subsidise the good in Economy, Taxes & levers."
const BOUNTY_CHARTER_SHORT := "Charter: subsidise goods in Economy, Taxes & levers"

## Lane v021-govfix G2/F2: why Post bounty is greyed out ("" = it may post), from the sim's state. food = public
## food now, cost = the most this bounty can pay (meals).
static func bounty_block(on: bool, is_chartered: bool, open_n: int, most: int, food: int) -> String:
	if not on:
		return "Bounties are not in this build yet"
	if is_chartered:
		return BOUNTY_CHARTER_SHORT
	if open_n >= most:
		return "%d bounties open: cancel one to post another" % most
	if food <= 0:
		return "Public food is empty: nobody could be paid for a delivery"
	return ""

## Lane v021-govfix F2: the cost line under the form; warns (true) when the public food holds less than the cost.
static func bounty_cost_line(cost: int, food: int) -> Array:
	if food < cost:
		return ["Public food %d is less than the %d meals this can cost: late deliveries go unpaid" % [food, cost], true]
	return ["Costs up to %d meals of public food (now %d), paid as they deliver" % [cost, food], false]

## "3 meals per 10 logs".
static func pay_text(res: int, reward: int) -> String:
	return "%d meal%s per %d %s" % [reward, "" if reward == 1 else "s", BOUNTY_UNITS_STEP, _res_name(res)]

## Who is gathering for a bounty: takers is the number of colonists on it (citizens.bounty_takers), or a list of them.
static func takers_text(takers) -> String:
	var n: int = (takers as Array).size() if takers is Array else (takers.size() if takers is PackedInt32Array else int(takers))
	if n <= 0:
		return "nobody on it yet"
	return "%d %s on it" % [n, "person" if n == 1 else "people"]

static func _res_name(res: int) -> String:
	return String(Defs.RES_NAMES[res]) if res >= 0 and res < Defs.RES_NAMES.size() else "?"

func _set_bounty_form(res: int, units: int, reward: int) -> void:
	bounty_res = res
	bounty_units = clampi(units, BOUNTY_UNITS_STEP, BOUNTY_UNITS_MAX)
	bounty_reward = clampi(reward, 1, BOUNTY_REWARD_MAX)
	refresh()

func _refresh_bounties(s) -> void:
	var on := UiApi.bounties_on(s)
	var rows := UiApi.bounty_rows(s)
	var most: int = int(UiApi.dc("BOUNTY_MAX", 3))
	_put(bounty_head, "Open bounties: %d of %d" % [rows.size(), most])
	var sig := str(on) + str(rows)
	if _sig.get("bounty", "") != sig and not EUI.held(bounty_box):
		_sig["bounty"] = sig
		EUI.clear(bounty_box)
		if not on:
			EUI.note(bounty_box, "Bounties are not in this build yet.")
		elif rows.is_empty():
			EUI.note(bounty_box, "No open bounties. Post one below.")
		for r in rows:
			var id: int = int(r.get("id", 0))
			var res: int = int(r.get("res", 0))
			var h := EUI.hbox(bounty_box, 4)
			h.name = "Bounty_%d" % id
			EUI.cell(h, _res_name(res).capitalize(), 50)
			EUI.cell(h, "%d / %d" % [int(r.get("done", 0)), int(r.get("units", 0))], 60, true)
			EUI.cell(h, "", 6)
			EUI.cell(h, pay_text(res, int(r.get("reward", 0))), 130)
			EUI.cell(h, takers_text(r.get("takers", 0)), 100)
			var paid := EUI.cell(h, "paid %d meals" % int(r.get("paid", 0)), 90)
			paid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			var cb := EUI.button(h, "Cancel")
			cb.name = "BountyCancel_%d" % id
			cb.tooltip_text = "Take the bounty down: nobody is paid for this good after now"
			cb.pressed.connect(func(): _send({"type": "cit_bounty", "op": "cancel", "id": id}, "Bounty cancelled"))
	for r in bounty_res_buttons:
		(bounty_res_buttons[r] as Button).set_pressed_no_signal(int(r) == bounty_res)
	_put(bounty_units_label, "%d %s" % [bounty_units, _res_name(bounty_res)])
	_put(bounty_reward_label, pay_text(bounty_res, bounty_reward))
	var food := _public_food(s)
	var ch := _is_chartered()
	for b: Button in bounty_form:
		b.disabled = ch
		b.tooltip_text = BOUNTY_CHARTER if ch else ""
	_put(bounty_how, BOUNTY_CHARTER if ch else BOUNTY_HOW)
	bounty_how.tooltip_text = bounty_how.text
	var why := bounty_block(on, ch, rows.size(), most, food)
	bounty_post.disabled = why != ""
	bounty_post.tooltip_text = BOUNTY_CHARTER if ch else why
	var warn := why != ""
	if why == "":
		var cl := bounty_cost_line(bounty_units / BOUNTY_UNITS_STEP * bounty_reward, food)
		why = String(cl[0])
		warn = bool(cl[1])
	_put(bounty_why, why)
	bounty_why.tooltip_text = why
	if warn:
		bounty_why.add_theme_color_override(&"font_color", WARN)
	else:
		bounty_why.add_theme_color_override(&"font_color", EUI.MUTED)

## The public food stock (meals), the sum the crew and bounties are paid from.
static func _public_food(s) -> int:
	var food := 0
	var cit = Contract.colony(s).cit
	for fr in Defs.FOOD_EAT_ORDER:
		food += cit.public_stock(fr)
	return food

func _post_bounty() -> void:
	if bounty_post.disabled:
		return
	var s = _sim()
	if not UiApi.on(s):
		return
	var ids: Array = []
	for r in UiApi.bounty_rows(s):
		ids.append(int(r.get("id", 0)))
	var what := "%d %s at %s" % [bounty_units, _res_name(bounty_res), pay_text(bounty_res, bounty_reward)]
	bounty_wait = {"tick": int(s.tick), "ids": ids, "text": what}
	_send({"type": "cit_bounty", "op": "post", "res": bounty_res, "units": bounty_units, "reward": bounty_reward},
		"Posting bounty: " + what)

## Lane v021-govfix G2b: the footer follows the sim's answer to a post: "Bounty posted" once its row shows, "not
## posted" once the sim has run past the command's tick with no new row (it refused: the toast says why).
func _check_bounty_wait(s) -> void:
	if bounty_wait.is_empty():
		return
	for r in UiApi.bounty_rows(s):
		if not (bounty_wait.ids as Array).has(int(r.get("id", 0))):
			_set_status("Bounty posted: " + String(bounty_wait.text))
			bounty_wait = {}
			return
	if int(s.tick) >= int(bounty_wait.tick) + 2:
		_set_status("Bounty not posted: the colony refused it (" + String(bounty_wait.text) + ")")
		bounty_wait = {}

# --- Stockpile ---------------------------------------------------------------------------------------------------

func _build_stock(pg: VBoxContainer) -> void:
	EUI.note(pg, "The public stock is yours (landing supplies, the levy, the hero and the crew); families own the rest.")
	var hd := EUI.hbox(pg, 4)
	EUI.cell(hd, "Good", 90)
	EUI.cell(hd, "Public", 60, true)
	EUI.cell(hd, "Families", 60, true)
	EUI.cell(hd, "Total", 60, true)
	stock_box = EUI.scroll(pg, Vector2(0, 140))
	WholeRows.watch(stock_box)
	stock_box.name = "Stock"
	short_label = EUI.note(pg, "")
	short_label.name = "Shortage"
	short_label.clip_text = true
	GameTheme.set_min(short_label, Vector2(PAGE_ART.x - 8, 0))

func _refresh_stock(s) -> void:
	var rows := UiApi.stock_rows(s)
	var sig := str(rows)
	if _sig.get("stock", "") != sig:
		_sig["stock"] = sig
		EUI.clear(stock_box)
		if rows.is_empty():
			EUI.note(stock_box, "The depots are empty.")
		for r in rows:
			var h := EUI.hbox(stock_box, 4)
			EUI.cell(h, Defs.RES_NAMES[int(r[0])], 90)
			EUI.cell(h, EUI.num(int(r[1])), 60, true)
			EUI.cell(h, EUI.num(int(r[2])), 60, true)
			EUI.cell(h, EUI.num(int(r[3])), 60, true)
	var sh := UiApi.shortage(s)
	var parts: Array = []
	for e in sh:
		parts.append("%s (wanted %d, offered %d)" % [Defs.RES_NAMES[int(e[0])], int(e[1]), int(e[2])])
	_put(short_label, "No market day yet." if sh.is_empty() and int(Contract.colony(s).cit.stats().get("market_days", 0)) == 0
		else ("Short at the last market day: " + ", ".join(parts) if not parts.is_empty() else "Nothing short at the last market day."))

# --- Economy -----------------------------------------------------------------------------------------------------

func _build_economy(pg: VBoxContainer) -> void:
	pg.alignment = BoxContainer.ALIGNMENT_CENTER
	var h := EUI.heading(pg, "Economy")
	h.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	econ_note = EUI.label(pg, "")
	econ_note.name = "EconNote"
	econ_note.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	var c := CenterContainer.new()
	c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	pg.add_child(c)
	econ_open_button = EUI.button(c, "Open the Economy window (Y)", 20)
	econ_open_button.name = "OpenEcon"
	econ_open_button.pressed.connect(func(): open_econ.emit())

## v021-spendlist: before the charter the state spends no money (the Economy window's "Where the money goes" list
## starts then); the Works crew is paid in meals. Also on the Economy window's no-charter page; tests read it.
const NO_STATE_SPEND := "No state spending yet: it starts at the charter. The Works crew is paid in meals (Works crew tab)."

func _refresh_economy(_s) -> void:
	# lane econ-tab-fix: an unwired lock used to read as "never chartered" in silence (cit_ui forgot it for a release).
	# Debug builds and tests say so once, so the suite's "script errors" catches a screen built without it.
	if not chartered.is_valid() and not _unwired_said and OS.is_debug_build():
		_unwired_said = true
		push_error("GovScreen.chartered is not wired (cit_ui sets it to main.econ_chartered): the Economy tab can never unlock")
	var on: bool = chartered.is_valid() and bool(chartered.call())
	econ_open_button.visible = on
	_put(econ_note, "Money, taxes, wages and businesses run in the Economy window." if on
		else "No economy yet: " + MenuRegistry.HINT_ECONOMY.to_lower() + ".\nUntil then families barter at market day.\n"
			+ NO_STATE_SPEND)

# --- Helpers -----------------------------------------------------------------------------------------------------

func _choice(parent: Control, text: String, art_w: int) -> Button:
	var b := EUI.button(parent, text)
	b.toggle_mode = true
	GameTheme.set_min(b, Vector2(art_w, 15))
	return b

func _crest(parent: Control, n: int) -> void:
	if _crest_api == null:
		_crest_api = load("res://ui/cit_ui.gd")
	_crest_api.crest_rect(parent, n)

static func _kind_name(kind: String) -> String:
	return String(Defs.bdef(kind).get("name", kind))

func _send(cmd: Dictionary, what: String) -> void:
	var s = _sim()
	if not UiApi.on(s):
		return
	cmd["tick"] = int(s.tick)
	sent.append(cmd)
	if sent.size() > 64:
		sent.pop_front()
	command.emit(cmd)
	if what != "":
		_set_status(what)

## Lane v021-govfix F3: a tab switch (or reopening) clears the footer's last message ("Bounty cancelled" never stays
## on the Stockpile tab); the live crew line (it follows the sim on every tab) stays.
func clear_stale_status() -> void:
	bounty_wait = {}
	if not status_label.text.begins_with(CREW_LINE_HEAD):
		_set_status("")

func _set_status(t: String) -> void:
	_put(status_label, t)

static func _put(l: Label, t: String) -> void:
	if l.text != t:
		l.text = t
