extends VBoxContainer
## Base of every economy page (one tab of ui/econ/econ_screen.gd). A page builds its controls once in
## build() and rewrites them in update(snap), which the host calls ONLY when the snapshot changed (once per
## econ hour, after a command, or on a tab switch to a stale page) while the screen is open. Never per frame.
## Actions go through send(cmd) (the host checks lever ownership and offers "Take back control" when an
## official runs it) or take_back(role_id). Sizes are art px on the 640x360 canvas (x2 at 720p, x3 at 1080p).
## Page content area: PAGE_SIZE art px (the host gives every page this box).

const EUI = preload("res://ui/econ/econ_ui.gd")
const DE = preload("res://sim/econ/defs_econ.gd")
const CE = preload("res://sim/econ/commands_econ.gd")
const GameTheme = preload("res://ui/game_theme.gd")
const P = preload("res://game/art/palette.gd")
const EconChart = preload("res://ui/econ/econ_chart.gd")
const EconStepper = preload("res://ui/econ/econ_stepper.gd")

const PAGE_SIZE := Vector2(608, 268)

var screen = null          # the host (econ_screen.gd)
var page_id := ""
var title := ""
var updates := 0           # how many times update() ran (tests: closed screens never update)
var snap: Dictionary = {}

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

## Tick to stamp on a new command.
func tick() -> int:
	return screen.source.tick() if screen != null else 0

## Send a command (host: lever-ownership check, take-back offer, then the command signal).
func send(cmd: Dictionary) -> void:
	if screen != null:
		screen.submit(cmd)

## Fire the official in `role_id` (control returns to the player at once).
func take_back(role_id: String) -> void:
	if screen != null:
		screen.take_back(role_id)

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
