extends VBoxContainer
## Automation rules for one building (stage 3), made to sit inside the building panel (a GamePanel:
## dark text on parchment). Rows:
##   Stop at   [-] 40 [+]  <output icon> logs      production target (0 = off)       needs Work orders
##   Keep      [-] 8  [+]  of each input            auto-restock (0 = recipe default)  needs Logistics
##   Priority  [Low] [Normal] [High]                hauling + auto-assign order        needs Work orders
##   [Auto-assign free workers: Off]                colony-wide toggle                 needs Logistics
## A row whose tech isn't researched is greyed with "Research <Name>" and its buttons disabled; a row
## that doesn't apply (no output to count, no inputs) is hidden. Shift-click +/- steps 5x.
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
const P = preload("res://game/art/palette.gd")
const OwnershipView = preload("res://game/ownership_view.gd")

const TARGET_STEP := 10
const RESTOCK_STEP := 2
## polish-b: what the colony-wide toggle does (sim/automation.gd tick), in the HUD's words.
const ASSIGN_TIP := "Every %d s, puts workers with no job into open jobs (High priority first), keeping 1 free per %d colonists for hauling. Buildings at their target let their workers go." % [Defs.AUTO_ASSIGN_TICKS / Defs.TICK_RATE, Defs.AUTO_IDLE_PER]
const BIG := 5                       # shift-click multiplier
const PENDING_TICKS := Defs.TICK_RATE  # show a clicked value this long while the command is in flight
const PRIO_NAMES := ["Low", "Normal", "High"]
# QA 1210: a family's own building (own != 0) runs on the family's say; its per-building rows are hidden
# and this one line says why. The colony-wide auto-assign toggle stays (the government can use it).
const PRIVATE_NOTE := "Run by Family %d: the government can't set its work."
const PRIVATE_GONE_NOTE := "Privately run: the government can't set its work."

var building_id := 0
var head: Label
var rows := {}                       # rule -> HBoxContainer ("target", "restock", "prio", "auto_assign")
var lock_notes := {}                 # rule -> Label ("Research Work orders")
var values := {}                     # "target"/"restock" -> Label
var minus := {}                      # "target"/"restock" -> Button
var plus := {}
var out_icon: TextureRect
var out_name: Label
var prio_btns: Array = []            # Low, Normal, High (toggle buttons in one group)
var assign_btn: Button
var private_note: Label              # shown in place of the per-building rows on a private building
var _sim = null
var _pending := {}                   # rule -> [value, until tick]

func _init() -> void:
	name = "AutomationPanel"
	GameTheme.set_sep(self, 2)
	head = _label(self, "Automation")
	head.theme_type_variation = &"PanelTitle"
	head.remove_theme_font_size_override(&"font_size")
	GameTheme.set_font(head, 1)
	_value_row("target", "Stop at")
	out_icon = TextureRect.new()
	out_icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	out_icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	out_icon.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	out_icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	GameTheme.set_min(out_icon, Vector2(16, 16))
	rows.target.add_child(out_icon)
	out_name = _label(rows.target, "")
	rows.target.move_child(lock_notes.target, -1)
	_value_row("restock", "Keep")
	private_note = _label(self, "")
	private_note.name = "PrivateNote"
	private_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	GameTheme.set_min(private_note, Vector2(150, 0))   # as BldgCrew's note: wraps, never a one-word-wide column
	private_note.add_theme_color_override(&"font_color", P.ROOF[1])
	private_note.visible = false
	move_child(private_note, 1)                  # right under the title, above the rows
	_label(rows.restock, "each")                 # short: keeps the building panel narrow (it sits right of the resource bar)
	rows.restock.tooltip_text = "Haulers keep this many of each input here (auto = the building's default)"
	rows.restock.move_child(lock_notes.restock, -1)

	var pr := _row("prio", "Priority")
	var group := ButtonGroup.new()
	for i in 3:
		var b := _button(pr, PRIO_NAMES[i])
		b.name = "Prio" + PRIO_NAMES[i]
		b.toggle_mode = true
		b.button_group = group
		b.pressed.connect(set_priority.bind(i))
		prio_btns.append(b)
	pr.move_child(lock_notes.prio, -1)

	var ar := _row("auto_assign", "")
	# polish-b: "free" = colonists with no job (sim/automation.gd tick: c.idle_count(); with citizens set_workers takes
	# works crew only), the HUD's "idle" (citizens off) / "unassigned" (on), not the people resting for their family.
	assign_btn = _button(ar, "Auto-assign free workers: Off")
	assign_btn.name = "AutoAssign"
	assign_btn.tooltip_text = ASSIGN_TIP
	assign_btn.pressed.connect(toggle_auto_assign)
	ar.move_child(lock_notes.auto_assign, -1)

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

static func lock_text(sim, rule: String) -> String:
	return "Research %s" % Contract.colony(sim).tech.name_of(Automation.RULE_TECH[rule])

## Next value after a +/- step (dir = +1 / -1) from `cur` (0 = off / default).
static func stepped(rule: String, cur: int, dir: int, big: bool, default_cap: int = 8) -> int:
	var st := (TARGET_STEP if rule == "target" else RESTOCK_STEP) * (BIG if big else 1)
	var mx := Defs.TARGET_MAX if rule == "target" else Defs.RESTOCK_MAX
	var base := cur
	if rule == "restock" and cur <= 0:
		base = default_cap
	var v := base + dir * st
	if rule == "restock" and cur <= 0 and dir < 0:
		v = base - st
	if dir > 0 and rule == "target" and cur <= 0:
		v = st
	return clampi(v, 0, mx)

# --- Public API ---------------------------------------------------------------------------------------

func show_building(sim, id: int) -> void:
	building_id = id
	_pending.clear()
	refresh(sim)

func building():
	if _sim == null:
		return null
	return Contract.colony(_sim).building(building_id)

## Values, locks, which rows apply. Cheap; call while the building panel is open.
func refresh(sim) -> void:
	_sim = sim
	var b = building()
	visible = b != null and _has_rules(b)
	if b == null:
		return
	var c = Contract.colony(sim)
	var priv := _private(b)
	private_note.visible = priv
	if priv:
		var k := OwnershipView.code(sim, b)
		private_note.text = PRIVATE_GONE_NOTE if k == 0 else PRIVATE_NOTE % k
	for rule in rows:
		var st := "" if rule == "auto_assign" and c.tech.rule_unlocked(Automation.RULE_TECH[rule]) else \
			("locked" if rule == "auto_assign" else rule_state(sim, b, rule))
		var row: HBoxContainer = rows[rule]
		row.visible = st != "n/a" and not (priv and rule != "auto_assign")
		var locked := st == "locked"
		# locked: the row keeps its name and says what to research in place of its controls (keeps
		# the building panel narrow); the controls stay disabled too
		var note: Label = lock_notes[rule]
		note.text = (("Auto-assign: " if rule == "auto_assign" else "") + lock_text(sim, rule)) if locked else ""
		note.visible = locked
		for ch in row.get_children():
			if ch is Button:
				(ch as Button).disabled = locked
			if ch != note and ch != row.get_child(0) or (rule == "auto_assign" and ch != note):
				(ch as Control).visible = not locked
	# target
	var r := Automation.output_res(c, b)
	if r >= 0:
		out_icon.texture = Inventory.good_icon(r)
		out_name.text = String(Defs.RES_NAMES[r])
		rows.target.tooltip_text = "Workers stop while the colony holds this many %s" % out_name.text
	var tv := _shown("target", int(b.get("target", 0)))
	(values.target as Label).text = "off" if tv <= 0 else str(tv)
	minus.target.disabled = minus.target.disabled or tv <= 0
	# restock
	var rv := _shown("restock", int(b.get("restock", 0)))
	(values.restock as Label).text = "auto %d" % _default_cap(b) if rv <= 0 else str(rv)
	# priority
	var pv := _shown("prio", Automation.prio(b))
	for i in 3:
		(prio_btns[i] as Button).set_pressed_no_signal(i == pv)
	var on := bool(_shown("auto_assign", 1 if c.auto_assign else 0))
	assign_btn.text = "Auto-assign free workers: %s" % ("On" if on else "Off")
	assign_btn.set_pressed_no_signal(on)

## +/- on the target or restock row (big = shift: 5 steps).
func step(rule: String, dir: int, big: bool = false) -> void:
	var b = building()
	if b == null or _private(b) or rule_state(_sim, b, rule) != "":
		return
	var cur := _shown(rule, int(b.get(rule, 0)))
	var v := stepped(rule, cur, dir, big, _default_cap(b))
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

## A family's own building: the government can't set its per-building rules (UI policy; see PRIVATE_NOTE).
static func _private(b: Dictionary) -> bool:
	return int(b.get("own", 0)) != 0

func _default_cap(b: Dictionary) -> int:
	var d := Defs.bdef(b.kind)
	var rc: Dictionary = d.get("recipe", d.get("craft", {}))
	return int(rc.get("cap", Defs.SAWMILL_INPUT_CAP))

## Buildings with nothing to automate (poles, wells, crates...) still show priority + auto-assign
## only when they have workers; with no workers and no output the panel hides itself.
func _has_rules(b: Dictionary) -> bool:
	return int(Defs.bdef(b.kind).get("cap", 0)) > 0 or Automation.output_res(Contract.colony(_sim), b) >= 0 \
		or not Automation.inputs(b).is_empty()

func _row(rule: String, text: String) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.name = "Row_" + rule
	GameTheme.set_sep(row, 3)
	add_child(row)
	if text != "":
		var l := _label(row, text)
		GameTheme.set_min(l, Vector2(40, 0))
	var note := _label(row, "")
	note.name = "Lock"
	note.add_theme_color_override(&"font_color", P.ROOF[1])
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
	GameTheme.set_min(v, Vector2(30, 0))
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
