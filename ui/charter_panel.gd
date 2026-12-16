extends VBoxContainer
## Lane charter: the Town Hall's charter section inside the building panel (ui/colony_hud.gd; a GamePanel, dark text on
## parchment). DESIGN "Stage 4 scope: Economy" (L1b "the charter / Town Hall") and "People run themselves" (Owen 12-05:
## the charter can be signed any time once the Town Hall exists, warning under 60 people).
##   finished hall, no charter:  what the charter switches on + [Sign the town charter]
##   after the first press:      "Sign it now? It can't be undone." (+ the small-town warning) + [Sign it] [Not yet]
##   after [Sign it]:            the existing econ_charter command (CE.charter) goes out through `command`; "Signing..."
##                                until the sim answers (a refusal shows as the sim's toast and the button comes back)
##   chartered:                  "Town charter: signed" + the town's currency name and symbol
## Hidden for any other building and for an unfinished hall. Visual only: no econ logic here (sim/charter.gd gates it).
## Wiring: charter = preload("res://ui/charter_panel.gd").new(); <panel vbox>.add_child(charter);
##   charter.command.connect(...); charter.show_building(sim, id) on open; charter.refresh(sim) while open.

signal command(cmd: Dictionary)

const GameTheme = preload("res://ui/game_theme.gd")
const Charter = preload("res://sim/charter.gd")
const Contract = preload("res://ui/contract.gd")   # lane mp-ui-s1b: MY colony / trade / hero (player 0 in single player)
const CE = preload("res://sim/econ/commands_econ.gd")
const GoalCards = preload("res://ui/goal_cards.gd")   # simp-b: the "Your first steps" card's steps (read only)

const WRAP := 150                    # art px: same wrap width as the building panel's long lines
const PENDING_TICKS := 45            # "Signing..." at most this long (commands land at the next tick boundary)
const EXPLAIN := "The town charter turns the camp into a town. It brings in the town's own money, a treasury, taxes " + \
	"and an interest rate. People start earning wages, buying goods and opening businesses; you steer them from the " + \
	"Economy menu (G)."
## v021-simp-names: in a citizens world slot 6 / G open Government, so the Economy window is named by its own key.
const ECON_WHERE := "Economy menu (G)"
const ECON_WHERE_CIT := "Economy window (Y, or Government > Economy)"
const EXPLAIN_CIT := "The town charter turns the camp into a town. It brings in the town's own money, a treasury, " + \
	"taxes and an interest rate. People start earning wages, buying goods and opening businesses; you steer them " + \
	"from the " + ECON_WHERE_CIT + "."

var building_id := -1
var head: Label
var info: Label
var sign_btn: Button
var confirm_row: HBoxContainer
var yes_btn: Button
var no_btn: Button
var armed := false                   # the first press asked to confirm
var _sent_until := -1                # tick: the command is in flight until then
var _sim

func _init() -> void:
	name = "CharterPanel"
	GameTheme.set_sep(self, 2)
	head = _label("Town charter")
	head.theme_type_variation = &"PanelTitle"
	head.remove_theme_font_size_override(&"font_size")
	GameTheme.set_font(head, 1)
	info = _label("")
	info.name = "CharterInfo"
	info.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	GameTheme.set_min(info, Vector2(WRAP, 0))
	sign_btn = _button(self, "Sign the town charter")
	sign_btn.name = "SignCharter"
	sign_btn.pressed.connect(press_sign)
	confirm_row = HBoxContainer.new()
	GameTheme.set_sep(confirm_row, 3)
	add_child(confirm_row)
	yes_btn = _button(confirm_row, "Sign it")
	yes_btn.name = "ConfirmCharter"
	yes_btn.pressed.connect(press_confirm)
	no_btn = _button(confirm_row, "Not yet")
	no_btn.name = "CancelCharter"
	no_btn.pressed.connect(press_cancel)
	visible = false

func _label(text: String) -> Label:
	var l := Label.new()
	l.text = text
	GameTheme.set_font(l, 1)
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(l)
	return l

func _button(parent: Node, text: String) -> Button:
	var b := Button.new()
	b.text = text
	b.focus_mode = Control.FOCUS_NONE
	b.theme_type_variation = &"GameButton"
	GameTheme.set_font(b, 1)
	parent.add_child(b)
	return b

## A fresh open (another building, or the panel reopened): forgets a half-done confirm.
func show_building(sim, id: int) -> void:
	building_id = id
	armed = false
	_sent_until = -1
	refresh(sim)

## First press: ask to confirm.
func press_sign() -> void:
	armed = true
	if _sim != null:
		refresh(_sim)

## Second press: send the existing econ_charter command (the sim checks the hall and refuses a second charter).
func press_confirm() -> void:
	if _sim == null or not armed:
		return
	armed = false
	_sent_until = int(_sim.tick) + PENDING_TICKS
	command.emit(CE.charter(int(_sim.tick)))
	refresh(_sim)

func press_cancel() -> void:
	armed = false
	if _sim != null:
		refresh(_sim)

## The small-town warning ("" at WARN_POP people or more).
static func warning(c) -> String:
	var n: int = c.population()
	if n >= Charter.WARN_POP:
		return ""
	return "Only %d people live here. A town this small has few workers and buyers, so businesses start slowly " % n + \
		"(%d or more is better)." % Charter.WARN_POP

## simp-b (review item 4): while a first step is still open, the signed text points at the card that lists them.
const FIRST_HINT := "Close this panel to see your first steps on the card at the left; each ticks off by itself."

static func first_open(c) -> bool:
	for r: Array in GoalCards.first_steps(c):
		if not bool(r[1]):
			return true
	return false

## Cheap; the building panel calls it 4x a second while open.
func refresh(sim) -> void:
	_sim = sim
	var c = Contract.colony(sim)
	var b = c.building(building_id)
	var on: bool = b != null and String(b.kind) == Charter.KIND and bool(b.done)
	if visible != on:
		visible = on
	if not on:
		return
	var txt := ""
	var signing := false
	var asking := false
	if Charter.chartered(c):
		txt = "Signed. The town's money is the %s (%s).\nTaxes, the interest rate and businesses: %s." % [
			Charter.currency_name(c), Charter.currency_symbol(c),
			ECON_WHERE_CIT if Charter.citizens_world(c) else ECON_WHERE]
		if first_open(c):
			txt += "\n" + FIRST_HINT
		_sent_until = -1
		armed = false
	elif _sent_until >= 0 and int(sim.tick) <= _sent_until:
		txt = "Signing the charter..."
		signing = true
	elif armed:
		var w := warning(c)
		txt = "Sign the town charter now? It can't be undone." + ("\n" + w if w != "" else "")
		asking = true
	else:
		_sent_until = -1
		txt = (EXPLAIN_CIT + "\n" + Charter.CITIZENS_NOTE) if Charter.citizens_world(c) else EXPLAIN   # lane charter-handover
	if info.text != txt:
		info.text = txt
	var sign_vis: bool = not Charter.chartered(c) and not signing and not asking
	if sign_btn.visible != sign_vis:
		sign_btn.visible = sign_vis
	if sign_btn.disabled:              # lane charter-handover: citizens worlds sign too (v016 disabled it there)
		sign_btn.disabled = false
		sign_btn.tooltip_text = ""
	if confirm_row.visible != asking:
		confirm_row.visible = asking
