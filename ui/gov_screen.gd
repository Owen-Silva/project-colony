extends CanvasLayer
## The Government screen (lane cit-ui, plan phase 2 CIT-UI; DESIGN "People run themselves; Owen is the government").
## Menu slot 6 (G) in a world with citizens on (ui/cit_ui.gd swaps it in; citizens off = the Economy slot as today).
## Tabs: Laws (landing presets, rations, levy, shelter grant, work day, night work, immigration), Works crew (hire and
## fire with `cit_crew`; a hint when public sites wait with no crew), Priorities (public sites waiting, haul priority
## of public buildings), Petitions (approval + the families' open petitions), Stockpile (public / families / total per
## good + the last market day's shortages) and Economy (opens the Economy window after the charter).
## Every number is live sim state read through sim/citizens/ui_api.gd (read-only). Changes go out only as command dicts
## (`command` signal -> main enqueues), and a button shows the sim's value, never a local guess, so a refused command
## simply leaves the old value lit (the sim toasts why). Laws the colony does not apply yet (work day, night work:
## UiApi.LAW_APPLIED) show their value with a "Coming" tag and their buttons disabled.
## Cost: closed = nothing (hidden, processing off). Open = one refresh every POLL_S of the shown tab: labels are written
## only when their text changes and list rows are rebuilt only when the list's signature changes.

signal command(cmd: Dictionary)
signal open_econ
signal closed

const EUI = preload("res://ui/econ/econ_ui.gd")
const UiApi = preload("res://sim/citizens/ui_api.gd")
const DC = preload("res://sim/citizens/defs_cit.gd")
const Defs = preload("res://sim/defs.gd")
const Commands = preload("res://sim/commands.gd")
const GameTheme = preload("res://ui/game_theme.gd")
const MenuRegistry = preload("res://ui/menu_registry.gd")

const TABS := [["laws", "Laws"], ["crew", "Works crew"], ["priorities", "Priorities"], ["petitions", "Petitions"],
	["stock", "Stockpile"], ["economy", "Economy"]]
const PANEL_ART := Vector2(600, 284)
const PAGE_ART := Vector2(584, 214)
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
	["work_day", "Work day", [["short", "Short"], ["normal", "Normal"], ["long", "Long"]], "Hours and output"],
	["night_work", "Night work", [["home", "Home at dusk"], ["fires", "By the fires"]], "Work in campfire light"],
]
const IMMIGRATION := [["open", "Open"], ["limited", "Limited"], ["closed", "Closed"]]
const LEVY_STEP := 500
const COMING := "Coming later: bounties, grants, the public stall, land-use painting, declining a petition."
const HIRE_FIRST := 3

var sim_getter: Callable           # () -> the Sim (cit_ui: main.sim)
var chartered: Callable            # () -> bool (cit_ui: main.econ_chartered); unset = never
var root: Control
var panel: PanelContainer
var title: Label
var info: Label
var tabs: HBoxContainer
var tab_buttons := {}
var pages := {}                    # tab id -> VBoxContainer
var status_label: Label
var current := "laws"
var polls := 0                     # refreshes while open (tests: 0 while closed)
var sent: Array = []               # commands emitted (tests read it; capped)
# Laws
var law_buttons := {}              # law -> {value: Button}
var preset_buttons := {}           # preset id -> Button
var levy_label: Label
var levy_note: Label
# Crew
var hire_button: Button
var crew_slots_label: Label
var crew_pay_label: Label
var crew_status: Label
var crew_cost: Label
var crew_hint: Label
var crew_rows: Control
# Lists (rebuilt on signature change)
var sites_box: VBoxContainer
var prio_box: VBoxContainer
var petitions_box: VBoxContainer
var stock_box: VBoxContainer
var short_label: Label
var approval_label: Label
var approval_bar: ProgressBar
var econ_open_button: Button
var econ_note: Label
var _sig := {}
var _open := false
var _since := 0.0
var _crest_api = null

func _init() -> void:
	layer = 8
	root = Control.new()
	root.name = "GovRoot"
	GameTheme.apply(root)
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
	title = Label.new()
	title.text = "Government"
	title.theme_type_variation = &"PanelTitle"
	title.mouse_filter = Control.MOUSE_FILTER_IGNORE
	top.add_child(title)
	info = EUI.note(top, "")
	info.name = "Info"
	EUI.spacer(top)
	EUI.note(top, "G or Esc to close")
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

# --- Open / close ------------------------------------------------------------------------------------------------

func open(_unused = null) -> void:
	_open = true
	root.visible = true
	_since = 0.0
	_sig.clear()
	set_process(true)
	show_tab(current)

func close() -> void:
	if not _open:
		return
	_open = false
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
	current = id
	for tid in pages:
		pages[tid].visible = tid == id
		(tab_buttons[tid] as Button).set_pressed_no_signal(tid == id)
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

## Rewrite the header and the shown tab from the sim (labels only on change, lists only on a new signature).
func refresh() -> void:
	if not _open:
		return
	polls += 1
	var s = _sim()
	if not UiApi.on(s):
		_put(info, "Citizens are off in this world")
		return
	_put(info, "Day %d   %d people in %d families   Approval %d" % [int(s.day), UiApi.people(s),
		UiApi.family_ids(s).size(), UiApi.approval(s)])
	match current:
		"laws": _refresh_laws(s)
		"crew": _refresh_crew(s)
		"priorities": _refresh_priorities(s)
		"petitions": _refresh_petitions(s)
		"stock": _refresh_stock(s)
		"economy": _refresh_economy(s)

# --- Laws --------------------------------------------------------------------------------------------------------

func _build_laws(pg: VBoxContainer) -> void:
	var pr := EUI.hbox(pg, 3)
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
		var h := EUI.hbox(pg, 3)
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
	var lv := EUI.hbox(pg, 3)
	EUI.cell(lv, "Levy", NAME_W)
	var minus := EUI.button(lv, "-5 %")
	minus.name = "LevyDown"
	minus.pressed.connect(func(): _step_levy(-LEVY_STEP))
	levy_label = EUI.cell(lv, "", 34, true)
	levy_label.name = "LevyValue"
	var plus := EUI.button(lv, "+5 %")
	plus.name = "LevyUp"
	plus.pressed.connect(func(): _step_levy(LEVY_STEP))
	levy_note = EUI.note(lv, "")
	var im := EUI.hbox(pg, 3)
	EUI.cell(im, "Immigration", NAME_W)
	law_buttons["immigration"] = {}
	for ch in IMMIGRATION:
		var b := _choice(im, String(ch[1]), BTN_W)
		b.name = "Imm_" + String(ch[0])
		var v: String = ch[0]
		b.pressed.connect(func(): _send({"type": "set_immigration_policy", "policy": v}, "Immigration: " + v))
		law_buttons["immigration"][v] = b
	EUI.note(im, "Who may settle here")
	EUI.note(pg, COMING)

func _refresh_laws(s) -> void:
	var laws := UiApi.laws(s)
	for law in law_buttons:
		var cur := ""
		if law == "immigration":
			cur = String(s.families.policy) if s.get("families") != null else ""
		else:
			cur = str(laws.get(law, ""))
		for v in law_buttons[law]:
			var b: Button = law_buttons[law][v]
			b.set_pressed_no_signal(v == cur)
	for p in PRESETS:
		var on := true
		var want: Dictionary = p[2]
		for k in want:
			if str(laws.get(k, "")) != str(want[k]):
				on = false
		(preset_buttons[String(p[0])] as Button).set_pressed_no_signal(on)
	var levy: int = int(laws.get("levy", 0))
	_put(levy_label, EUI.pct(levy))
	_put(levy_note, "of every family deposit goes public" + ("; over 30 % lowers approval" if levy > DC.LEVY_UNPOPULAR
		else ""))

func _send_law(law: String, v) -> void:
	_send({"type": "cit_law", "name": law, "value": v}, "Law: %s = %s" % [law, str(v)])

func _send_preset(laws: Dictionary) -> void:
	for cmd in preset_commands(laws):
		_send(cmd, "")
	_set_status("Landing laws sent")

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
	if not UiApi.on(s):
		return
	var v := clampi(int(UiApi.laws(s).get("levy", 0)) + d, 0, DC.LEVY_MAX)
	_send_law("levy", v)

# --- Works crew --------------------------------------------------------------------------------------------------

func _build_crew(pg: VBoxContainer) -> void:
	EUI.heading(pg, "Works crew")
	EUI.label(pg, "Government workers: they build and run public works and take your orders in Command mode.")
	hire_button = EUI.button(pg, "Hire a works crew of %d" % HIRE_FIRST, 20)
	hire_button.name = "HireCrew"
	hire_button.pressed.connect(func(): _send_crew(HIRE_FIRST, -1))
	crew_rows = EUI.vbox(pg, 3)
	var r1 := EUI.hbox(crew_rows, 3)
	EUI.cell(r1, "Places", NAME_W)
	var fire := EUI.button(r1, "Fire all")
	fire.name = "CrewFireAll"
	fire.pressed.connect(func(): _send_crew(0, -1))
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
	var r2 := EUI.hbox(crew_rows, 3)
	EUI.cell(r2, "Pay", NAME_W)
	var pdn := EUI.button(r2, " - ")
	pdn.name = "PayDown"
	pdn.pressed.connect(func(): _step_crew(0, -1))
	crew_pay_label = EUI.cell(r2, "", 96, true)
	crew_pay_label.name = "CrewPay"
	var pup := EUI.button(r2, " + ")
	pup.name = "PayUp"
	pup.pressed.connect(func(): _step_crew(0, 1))
	crew_status = EUI.label(pg, "")
	crew_status.name = "CrewStatus"
	EUI.note(pg, "Adults volunteer when the pay is worth more to their family than their best other work.")
	crew_cost = EUI.note(pg, "")
	crew_cost.name = "CrewCost"
	crew_hint = EUI.label(pg, "")
	crew_hint.name = "CrewHint"
	crew_hint.add_theme_color_override(&"font_color", WARN)
	crew_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	GameTheme.set_min(crew_hint, Vector2(PAGE_ART.x - 8, 0))

## The hint shown when public works wait (also read by tests): "" = nothing to say.
static func crew_hint_text(slots: int, hired: int, sites: int, pay_need: int, food: int) -> String:
	if sites > 0 and slots == 0:
		return "%d public site%s waiting and no works crew: only the hero can build %s. Hire a crew above." % [
			sites, "" if sites == 1 else "s", "it" if sites == 1 else "them"]
	if slots > 0 and hired == 0:
		return "No volunteers yet. Families decide about every 2 game minutes; raise the pay if the places stay empty."
	if pay_need > food:
		return "The public stock holds %d food: not enough to pay the whole crew at sunrise." % food
	return ""

func _refresh_crew(s) -> void:
	var cr := UiApi.crew(s)
	var slots: int = int(cr.slots)
	var hired: int = int(cr.hired)
	var pay: int = int(cr.pay)
	hire_button.visible = slots == 0
	_put(crew_slots_label, str(slots))
	_put(crew_pay_label, "%d meal%s a day" % [pay, "" if pay == 1 else "s"])
	_put(crew_status, "Hired: %d of %d place%s filled" % [hired, slots, "" if slots == 1 else "s"])
	var food := 0
	for r in Defs.FOOD_EAT_ORDER:
		food += s.colony.cit.public_stock(r)
	var need := hired * pay
	_put(crew_cost, "Paid at sunrise from public food: %d x %d = %d meals a day (public food now %d)." % [hired, pay,
		need, food])
	var t := crew_hint_text(slots, hired, UiApi.public_sites(s).size(), need, food)
	_put(crew_hint, t)
	crew_hint.visible = t != ""

func _send_crew(slots: int, pay: int) -> void:
	var s = _sim()
	if not UiApi.on(s):
		return
	var cr := UiApi.crew(s)
	var n := clampi(slots, 0, DC.CREW_SLOTS_MAX)
	var p: int = int(cr.pay) if pay < 0 else clampi(pay, 0, 20)
	_send({"type": "cit_crew", "slots": n, "pay": p}, "Works crew: %d places at %d meals a day" % [n, p])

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
	sites_box.name = "Sites"
	var r := EUI.vbox(row, 2)
	r.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	EUI.heading(r, "Haul priority")
	EUI.note(r, "Haulers serve high-priority public buildings first")
	prio_box = EUI.scroll(r, Vector2(0, 150))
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
			EUI.cell(h, "not started" if int(d.progress) == 0 else "%d %% built" % (int(d.progress) * 100 / b), 70, true)
	var bl := UiApi.public_buildings(s)
	var unlocked: bool = s.colony.tech.rule_unlocked("work_orders")
	sig = str(bl) + str(unlocked)
	if _sig.get("prio", "") != sig:
		_sig["prio"] = sig
		EUI.clear(prio_box)
		if not unlocked:
			EUI.note(prio_box, "Research %s to set priorities." % s.colony.tech.name_of("work_orders"))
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

func _build_petitions(pg: VBoxContainer) -> void:
	var h := EUI.hbox(pg, 6)
	EUI.heading(h, "Approval")
	approval_bar = EUI.bar(h, 100)
	approval_bar.max_value = 100
	approval_label = EUI.label(h, "")
	approval_label.name = "Approval"
	EUI.note(pg, "Families ask for public works only you can build. Place what they ask for to meet it: their approval rises.")
	petitions_box = EUI.scroll(pg, Vector2(0, 160))
	petitions_box.name = "Petitions"

func _refresh_petitions(s) -> void:
	var a := UiApi.approval(s)
	approval_bar.value = a
	_put(approval_label, "%d of 100" % a)
	var ps := UiApi.petitions(s)
	var sig := str(ps)
	if _sig.get("pet", "") == sig:
		return
	_sig["pet"] = sig
	EUI.clear(petitions_box)
	if ps.is_empty():
		EUI.note(petitions_box, "No open petitions.")
	for p in ps:
		var h := EUI.hbox(petitions_box, 4)
		_crest(h, int(p[0]))
		EUI.label(h, "Family %d asks for %s" % [int(p[0]), String(p[1])])

# --- Stockpile ---------------------------------------------------------------------------------------------------

func _build_stock(pg: VBoxContainer) -> void:
	EUI.note(pg, "The public stock is yours (landing supplies, the levy, the hero and the crew); families own the rest.")
	var hd := EUI.hbox(pg, 4)
	EUI.cell(hd, "Good", 90)
	EUI.cell(hd, "Public", 60, true)
	EUI.cell(hd, "Families", 60, true)
	EUI.cell(hd, "Total", 60, true)
	stock_box = EUI.scroll(pg, Vector2(0, 140))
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
	_put(short_label, "No market day yet." if sh.is_empty() and int(s.colony.cit.stats().get("market_days", 0)) == 0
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
	econ_open_button = EUI.button(c, "Open the Economy window", 20)
	econ_open_button.name = "OpenEcon"
	econ_open_button.pressed.connect(func(): open_econ.emit())

func _refresh_economy(_s) -> void:
	var on: bool = chartered.is_valid() and bool(chartered.call())
	econ_open_button.visible = on
	_put(econ_note, "Money, taxes, wages and businesses run in the Economy window." if on
		else "No economy yet: " + MenuRegistry.HINT_ECONOMY.to_lower() + ".\nUntil then families barter at market day.")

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

func _set_status(t: String) -> void:
	_put(status_label, t)

static func _put(l: Label, t: String) -> void:
	if l.text != t:
		l.text = t
