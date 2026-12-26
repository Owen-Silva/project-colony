extends VBoxContainer
## Automation rules for one building (stage 3), made to sit inside the building panel (a GamePanel:
## dark text on parchment). Rows:
##   Stop at   [-] 40 [+]  <output icon> logs      production target (0 = off)       needs Work orders
##   Keep      [-] 8  [+]  of each input            auto-restock (0 = recipe default)  needs Logistics
##   Priority  [Low] [Normal] [High]                hauling + auto-assign order        needs Work orders
##   [Auto-assign workers: Off]                     colony-wide toggle                 needs Logistics
## Locked rows share one research hint BELOW the rules that work (above them it read as if those were locked too). Rows that don't apply (no output to count,
## no inputs) stay hidden. Shift-click +/- steps 5x.
## Visual only: every change is a Command dict (sim/commands.gd) sent through `command`. Part B wiring:
##   auto = preload("res://ui/automation_panel.gd").new(); <building panel vbox>.add_child(auto)
##   auto.command.connect(_enqueue_ui_command); auto.show_building(sim, id); auto.refresh(sim) while open
## (or instantiate res://ui/automation_panel.tscn).

signal command(cmd: Dictionary)

const Defs = preload("res://sim/defs.gd")
const Commands = preload("res://sim/commands.gd")
const Automation = preload("res://sim/automation.gd")
const Contract = preload("res://ui/contract.gd")   # lane mp-ui-s1b: MY colony / trade / hero (player 0 in single player)
const GameTheme = preload("res://ui/game_theme.gd")
const Inventory = preload("res://ui/inventory.gd")
const EconUi = preload("res://ui/econ/econ_ui.gd")
const OwnershipView = preload("res://game/ownership_view.gd")

const TARGET_STEP := 10
const RESTOCK_STEP := 2
## polish-b: what the colony-wide toggle does (sim/automation.gd tick), in the HUD's words.
const ASSIGN_TIP := "Every %d s, puts workers with no job into open jobs (High priority first), keeping 1 free per %d colonists for hauling. Buildings at their target let their workers go." % [Defs.AUTO_ASSIGN_TICKS / Defs.TICK_RATE, Defs.AUTO_IDLE_PER]
const BIG := 5                       # shift-click multiplier
const LOCK_MARGIN := 24              # art px kept free beside the locked-rules line on a narrow screen (panel pad + edge)
const PENDING_TICKS := Defs.TICK_RATE  # show a clicked value this long while the command is in flight
const PRIO_NAMES := ["Low", "Normal", "High"]
# polish-1210: a family's own building (own != 0) runs on the family's say: the whole panel stays hidden there
# (no government controls, no locked-rule text); the building panel's ownership line (own_marks.gd PRIVATE_LINE)
# is the one line that says so.

var building_id := 0
var head: Label
var rows := {}                       # rule -> HBoxContainer ("target", "restock", "prio", "auto_assign")
var lock_summary: Label
var lock_notes := {}                 # hidden per-rule text read by QA
var values := {}                     # "target"/"restock" -> Label
var minus := {}                      # "target"/"restock" -> Button
var plus := {}
var out_icon: TextureRect
var out_name: Label
var keep_unit: Label                 # lane fs-fix-ui (item 6): the Keep row names its one input ("planks"), else "each"
var prio_btns: Array = []            # Low, Normal, High (toggle buttons in one group)
var assign_btn: Button
var _sim = null
var _pending := {}                   # rule -> [value, until tick]
var _lock_key := ""                  # _fit_lock: text | room | scale last fitted

func _init() -> void:
	name = "AutomationPanel"
	GameTheme.set_sep(self, 2)
	head = _label(self, "Automation")
	head.theme_type_variation = &"PanelTitle"
	head.remove_theme_font_size_override(&"font_size")
	GameTheme.set_font(head, 1)
	lock_summary = _label(self, "")
	lock_summary.name = "LockSummary"
	lock_summary.add_theme_color_override(&"font_color", GameTheme.TEXT_MUTED)   # look-lk5b #2: was EconUi.MUTED (~5:1)
	lock_summary.vertical_alignment = VERTICAL_ALIGNMENT_TOP   # a 2nd line grows the row down, never over its neighbours
	lock_summary.visible = false
	_value_row("target", "Stop at")
	out_icon = TextureRect.new()
	out_icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	out_icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	out_icon.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	out_icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	GameTheme.set_min(out_icon, Vector2(16, 16))
	rows.target.add_child(out_icon)
	out_name = _label(rows.target, "")
	_value_row("restock", "Keep")
	keep_unit = _label(rows.restock, "each")     # short: keeps the building panel narrow (it sits right of the resource bar)
	keep_unit.name = "Unit"
	rows.restock.tooltip_text = "Haulers keep this many of each input here (auto = the building's default)"

	var pr := _row("prio", "Priority")
	GameTheme.set_sep(pr, 0)       # v034-join: the buttons' own frames part them; the widest row of 17 cards
	var group := ButtonGroup.new()
	for i in 3:
		var b := _button(pr, PRIO_NAMES[i])
		b.name = "Prio" + PRIO_NAMES[i]
		b.toggle_mode = true
		b.button_group = group
		b.pressed.connect(set_priority.bind(i))
		prio_btns.append(b)

	var ar := _row("auto_assign", "")
	# polish-b: "free" = colonists with no job (sim/automation.gd tick: c.idle_count(); with citizens set_workers takes
	# works crew only), the HUD's "idle" (citizens off) / "unassigned" (on), not the people resting for their family.
	assign_btn = _button(ar, "Auto-assign workers: Off")
	assign_btn.name = "AutoAssign"
	assign_btn.tooltip_text = ASSIGN_TIP
	assign_btn.pressed.connect(toggle_auto_assign)
	move_child(lock_summary, -1)

# --- Pure helpers (tests use these) -----------------------------------------------------------------

## "" = the rule can be set on b; "locked" = its tech isn't researched; "n/a" = doesn't apply.
static func rule_state(sim, b: Dictionary, rule: String) -> String:
	var c = Contract.colony(sim)
	if not c.tech.rule_unlocked(Automation.RULE_TECH[rule]):
		return "locked"
	match rule:
		"target":
			if Automation.output_res(c, b) < 0:
				return "n/a"
		"restock":
			if Automation.inputs(b).is_empty():
				return "n/a"
	return ""

## Lane fs-fix-ui (item 6): what the Keep row counts. "Keep 18 each" on a research hut read as nothing; one input
## is named ("Keep 18 planks"), several stay "each".
static func keep_word(b: Dictionary) -> String:
	var ins := Automation.inputs(b)
	if ins.size() != 1:
		return "each"
	var r := int((ins[0] as Array)[0])
	return String(Defs.RES_NAMES[r]) if r >= 0 and r < Defs.RES_NAMES.size() else "each"

static func lock_text(sim, rule: String) -> String:
	return "Research %s" % Contract.colony(sim).tech.name_of(Automation.RULE_TECH[rule])

## Next value after a +/- step (dir = +1 / -1) from `cur` (0 = off / default).
## `least` = one batch: a Keep rule is never less (Automation.in_cap); a step down from there is auto again.
static func stepped(rule: String, cur: int, dir: int, big: bool, default_cap: int = 8, load: int = 1, least: int = 0) -> int:
	var st := (TARGET_STEP if rule == "target" else RESTOCK_STEP) * (BIG if big else 1)
	var mx := Defs.TARGET_MAX if rule == "target" else Defs.RESTOCK_MAX * load   # a grown building holds more (Automation.set_rule)
	var base := cur
	if rule == "restock" and cur <= 0:
		base = default_cap
	var v := base + dir * st
	if rule == "restock" and cur <= 0 and dir < 0:
		v = base - st
	if dir > 0 and rule == "target" and cur <= 0:
		v = st
	if rule == "restock" and v < least:
		v = 0 if dir < 0 and cur > 0 and cur <= least else least
	return clampi(v, 0, mx)

# --- Public API ---------------------------------------------------------------------------------------

func show_building(sim, id: int) -> void:
	building_id = id
	_pending.clear()
	refresh(sim)

func building():
	if not Contract.has_colony(_sim):
		return null
	return Contract.colony(_sim).building(building_id)

## Values, locks, which rows apply. Cheap; call while the building panel is open.
func refresh(sim) -> void:
	_sim = sim
	var b = building()
	visible = b != null and _has_rules(b) and not _private(b)
	if not visible:
		return
	var c = Contract.colony(sim)
	var missing := PackedStringArray()
	for rule in rows:
		var st := rule_state(sim, b, rule)
		var row: HBoxContainer = rows[rule]
		row.visible = st == ""
		var locked := st == "locked"
		lock_notes[rule].text = lock_text(sim, rule) if locked else ""
		if locked:
			var tech: String = c.tech.name_of(Automation.RULE_TECH[rule])
			if not missing.has(tech):
				missing.append(tech)
		for ch in row.get_children():
			if ch is Button:
				(ch as Button).disabled = locked
	lock_summary.visible = not missing.is_empty()
	if lock_summary.visible:
		var names := missing[0] if missing.size() == 1 else ", ".join(missing.slice(0, -1)) + " and " + missing[-1]
		lock_summary.text = "Locked: research %s for more rules" % names
		_fit_lock()
	# target
	out_name.visible = rows.target.visible   # the HUD may hide a duplicate output name each refresh
	var r := Automation.output_res(c, b)
	if r >= 0:
		out_icon.texture = Inventory.good_icon(r)
		out_name.text = String(Defs.RES_NAMES[r])
		rows.target.tooltip_text = "Workers stop while the colony holds this many %s" % out_name.text
	var tv := _shown("target", int(b.get("target", 0)))
	(values.target as Label).text = "off" if tv <= 0 else str(tv)
	minus.target.disabled = minus.target.disabled or tv <= 0
	# restock
	var rv := _keep(b)
	keep_unit.text = keep_word(b)
	rows.restock.tooltip_text = "Haulers keep this many %s here (auto = the building's default)" % (
		"of each input" if keep_unit.text == "each" else keep_unit.text)
	(values.restock as Label).text = "auto %d" % _default_cap(b) if rv <= 0 else str(rv)
	# priority
	var pv := _shown("prio", Automation.prio(b))
	for i in 3:
		(prio_btns[i] as Button).set_pressed_no_signal(i == pv)
	var on := bool(_shown("auto_assign", 1 if c.auto_assign else 0))
	assign_btn.text = "Auto-assign workers: %s" % ("On" if on else "Off")
	assign_btn.set_pressed_no_signal(on)

## v0.2.3 (OFF-BRIEF, lane v023-j1b): the locked-rules line is as wide as its text (so the desktop building panel
## keeps its width) but never wider than the screen less LOCK_MARGIN art px; past that it wraps. At 393x852 (ui_scale
## 2) the one-line text made the building panel 576 px wide, 215 px off the left edge.
## look-lk5b #2: it drew over the next line ("Dock 1: 1 line"): a word-wrapped label at its own exact one-line width
## could still break the last word, and its row (centred text) kept one line's height. Now one line is never wrapped,
## and a wrapped line asks for the height of all its lines (lock_fit), so the rows below move down. Full text kept.
func _fit_lock() -> void:
	if not is_inside_tree():
		return
	var k := maxf(1.0, GameTheme.ui_scale)
	var room := get_viewport_rect().size.x - LOCK_MARGIN * k
	var key := "%s|%d|%s" % [lock_summary.text, int(room), str(k)]
	if key == _lock_key:
		return
	_lock_key = key
	var m := lock_fit(lock_summary, room, k)
	lock_summary.autowrap_mode = TextServer.AUTOWRAP_OFF if m.x <= 0.0 else TextServer.AUTOWRAP_WORD_SMART
	lock_summary.custom_minimum_size = m

## The locked-rules label's minimum size for `room` px of screen: (0, 0) = it fits on one line (no wrap; the label
## sizes itself); else (wrap width, the height of every wrapped line incl. the label's line spacing).
static func lock_fit(l: Label, room: float, k: float) -> Vector2:
	var f := l.get_theme_font(&"font")
	var fs := l.get_theme_font_size(&"font_size")
	var pad := l.get_theme_stylebox(&"normal").get_minimum_size()
	var natural := ceilf(f.get_string_size(l.text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x) + 1.0 + pad.x
	var w := floorf(maxf(room, 60.0 * k))
	if natural <= w:
		return Vector2.ZERO
	var one := f.get_height(fs)
	var flags := TextServer.BREAK_MANDATORY | TextServer.BREAK_WORD_BOUND | TextServer.BREAK_ADAPTIVE
	var n := maxi(1, roundi(f.get_multiline_string_size(l.text, HORIZONTAL_ALIGNMENT_LEFT, w - pad.x, fs, -1, flags).y / one))
	return Vector2(w, ceilf(n * (one + l.get_theme_constant(&"line_spacing")) + pad.y))

## +/- on the target or restock row (big = shift: 5 steps).
func step(rule: String, dir: int, big: bool = false) -> void:
	var b = building()
	if b == null or _private(b) or rule_state(_sim, b, rule) != "":
		return
	var cur := _keep(b) if rule == "restock" else _shown(rule, int(b.get(rule, 0)))
	var v := stepped(rule, cur, dir, big, _default_cap(b), Automation.load_of(b), Automation.batch_need(b))
	if v == cur:
		return
	_pending[rule] = [v, int(_sim.tick) + PENDING_TICKS]
	if rule == "target":
		command.emit(Commands.set_target(int(_sim.tick), building_id, v))
	else:
		command.emit(Commands.set_restock(int(_sim.tick), building_id, v))
	refresh(_sim)

func set_priority(value: int) -> void:
	var b = building()
	if b == null or _private(b) or rule_state(_sim, b, "prio") != "":
		return
	if _shown("prio", Automation.prio(b)) == value:
		return
	_pending["prio"] = [value, int(_sim.tick) + PENDING_TICKS]
	command.emit(Commands.set_priority(int(_sim.tick), building_id, value))
	refresh(_sim)

func toggle_auto_assign() -> void:
	var c = Contract.colony(_sim) if _sim != null else null
	if c == null or not c.tech.rule_unlocked(Automation.RULE_TECH.auto_assign):
		return
	var on := not bool(_shown("auto_assign", 1 if c.auto_assign else 0))
	_pending["auto_assign"] = [1 if on else 0, int(_sim.tick) + PENDING_TICKS]
	command.emit(Commands.auto_assign(int(_sim.tick), on))
	refresh(_sim)

# --- Internals ----------------------------------------------------------------------------------------

## A clicked value wins until the sim shows it or PENDING_TICKS pass (commands apply next tick).
func _shown(rule: String, sim_value: int) -> int:
	if not _pending.has(rule):
		return sim_value
	var p: Array = _pending[rule]
	if sim_value == int(p[0]) or int(_sim.tick) > int(p[1]):
		_pending.erase(rule)
		return sim_value
	return int(p[0])

## Not the government's to run (a family's, a company's, or a public work no crew can staff): no per-building rules.
## UI policy (see PRIVATE_NOTE); the sim would take them, but its auto staffing skips every economy building.
static func _private(b: Dictionary) -> bool:
	return OwnershipView.owner_kind(b) != OwnershipView.PUBLIC

## The Keep rule as haulers follow it (0 = auto): never less than one batch.
func _keep(b: Dictionary) -> int:
	var v := _shown("restock", int(b.get("restock", 0)))
	return maxi(v, Automation.batch_need(b)) if v > 0 else 0

func _default_cap(b: Dictionary) -> int:
	return Automation.auto_cap(b)

## Buildings with nothing to automate (poles, wells, crates...) still show priority + auto-assign
## only when they have workers; with no workers and no output the panel hides itself.
func _has_rules(b: Dictionary) -> bool:
	return int(Defs.bdef(b.kind).get("cap", 0)) > 0 or Automation.output_res(Contract.colony(_sim), b) >= 0 \
		or not Automation.inputs(b).is_empty()

func _row(rule: String, text: String) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.name = "Row_" + rule
	GameTheme.set_sep(row, 1)      # v034-join: the widest rows set the card's width; over 181 art px it can't stand beside the bar
	add_child(row)
	if text != "":
		var l := _label(row, text)
		GameTheme.set_min(l, Vector2(38, 0))
	var note := _label(row, "")
	note.name = "Lock"
	note.visible = false
	rows[rule] = row
	lock_notes[rule] = note
	return row

func _value_row(rule: String, text: String) -> void:
	var row := _row(rule, text)
	var m := _button(row, "-")
	m.name = "Minus"
	GameTheme.set_min(m, Vector2(14, 15))
	m.pressed.connect(func(): step(rule, -1, Input.is_key_pressed(KEY_SHIFT)))
	var v := _label(row, "")
	v.name = "Value"
	v.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	GameTheme.set_min(v, Vector2(26, 0))
	var p := _button(row, "+")
	p.name = "Plus"
	GameTheme.set_min(p, Vector2(14, 15))
	p.pressed.connect(func(): step(rule, 1, Input.is_key_pressed(KEY_SHIFT)))
	values[rule] = v
	minus[rule] = m
	plus[rule] = p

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
	GameTheme.set_min(b, Vector2(0, 15))
	parent.add_child(b)
	return b
