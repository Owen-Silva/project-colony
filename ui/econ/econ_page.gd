extends VBoxContainer
## Base of every economy page (one tab of ui/econ/econ_screen.gd). A page builds its controls once in
## build() and rewrites them in update(snap), which the host calls ONLY when the snapshot changed (once per
## econ hour, after a command, or on a tab switch to a stale page) while the screen is open. Never per frame.
## Actions go through send(cmd) (v021-edminister: a lever an official runs still moves; the host toasts "You
## overruled ..." and the official stays on) or hand_back(role_id, key) (give a held setting back). Sizes are art px on the 640x360 canvas (x2 at 720p, x3 at 1080p).
## Page content area: PAGE_SIZE art px (the host gives every page this box).

const EUI = preload("res://ui/econ/econ_ui.gd")
const DE = preload("res://sim/econ/defs_econ.gd")
const CE = preload("res://sim/econ/commands_econ.gd")
const GameTheme = preload("res://ui/game_theme.gd")
const P = preload("res://game/art/palette.gd")
const EconChart = preload("res://ui/econ/econ_chart.gd")
const EconStepper = preload("res://ui/econ/econ_stepper.gd")

const PAGE_SIZE := Vector2(608, 258)

var screen = null          # the host (econ_screen.gd)
var page_id := ""
var title := ""
var updates := 0           # how many times update() ran (tests: closed screens never update)
var snap: Dictionary = {}
var short := 0              # lane edge-032: art px the window is too low for PAGE_SIZE (0 = the whole box); lists give them up

func _init() -> void:
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	GameTheme.set_sep(self, 3)

## Build the page's controls (called once by the host).
func build() -> void:
	pass

## Rewrite the page from a snapshot. Override; keep it proportional to the data (no per-frame work).
func update(_snap: Dictionary) -> void:
	pass

## Host entry: counts and stores, then update().
func refresh(s: Dictionary) -> void:
	snap = s
	updates += 1
	update(s)
	if short > 0:
		fit_short()

## Lane edge-032: the box is `art` px lower than PAGE_SIZE (the window stands above the menu bar).
func set_short(art: int) -> void:
	if art != short:
		short = art
		fit_short()

## The page's lists that give up the missing height: [list in its scroll area, width, full height] in art px.
func short_lists() -> Array:
	return []

func fit_short() -> void:
	for row in short_lists():
		GameTheme.set_min((row[0] as Control).get_parent() as Control, Vector2(row[1], int(row[2]) - short))

## Art px the page still needs over its box (0 = it fits).
func over() -> int:
	return maxi(0, ceili(get_combined_minimum_size().y / float(maxi(GameTheme.ui_scale, 1))) - (int(PAGE_SIZE.y) - short))

## A window too narrow for two columns has one. `w` = its width in art px, 0 = the page's own widths.
func widen(_w: int) -> void:
	pass

## Lane phone-tables: the page's tables, for a window held upright (EconPhone.cards: rows, caps, head, line).
func phone_tables() -> Array:
	return []

## The page made rows anew on a press: a phone lays them out now, not at the next look.
func refit() -> void:
	if screen is Object and "phone" in screen and screen.phone:
		screen.fit_phone()

## Tick to stamp on a new command.
func tick() -> int:
	return screen.source.tick() if screen != null else 0

## Send a command (host: overrule toast when an official runs the lever, then the command signal).
func send(cmd: Dictionary) -> void:
	if screen != null:
		screen.submit(cmd)

## Give a setting the player holds back to the official in `role_id` (key "" = every setting held from them).
func hand_back(role_id: String, key: String = "") -> void:
	if screen != null:
		screen.hand_back(role_id, key)

## Settings the player holds from role index r: [{key, label}] (snapshot officials.roles[r].held).
func held_of(r: int) -> Array:
	for row in (snap.get("officials", {}) as Dictionary).get("roles", []):
		if int(row.get("role", -1)) == r:
			return row.get("held", [])
	return []

## Who runs this command's lever ({} = the player).
func owner_of(cmd: Dictionary) -> Dictionary:
	return screen.source.lever_owner(cmd) if screen != null else EUI.lever_owner_snap(snap, cmd)

## Top causes of indicator `ind` (DE.Ind) for hover text.
func why(ind: int) -> Array:
	return screen.source.why(ind) if screen != null else []

## Money text in the planet's currency.
func money(mills: int) -> String:
	return EUI.money(snap, mills)

func money_short(mills: int) -> String:
	return EUI.money_short(snap, mills)

## Show a short line in the host's status strip.
func status(text: String) -> void:
	if screen != null:
		screen.set_status(text)
