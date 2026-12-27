extends CanvasLayer
## Goal cards (lane goal-cards): the view of my player's goal (sim/goals.gd). View-only: reads the sim, sends the
## "goal" command (sim/commands.gd) through main's UI command path, never writes sim state.
##
## - No active goal: a strip of up to three cards in the left column ("Choose a goal"); each card has its steps and
##   a Choose button. The x hides the strip ("dismiss"); a small "Goals" button brings it back ("show").
## - A little short of room (storm lines, the hosting chip): the compact strip (no descriptions) shows by itself.
## - The strip held back (no room under the Controls card / banner): the same small "Goals" button stands in, so a
##   waiting choice stays visible (shown "wait"). Pressing it ALWAYS shows the choice in that same refresh (lane
##   goal-cards-4): it puts the Controls card away; if the strip still has no room (STORAGE FULL up at 720p), the
##   compact strip (titles + steps, descriptions folded; same placement rules) stands in; if even that has no room,
##   the "Choose a goal" panel (the same cards side by side, centred under the banner on layer 9, under the toasts)
##   opens: it closes on a pick, the x, Esc or a click outside (shown "panel").
## - Build, Command and the building panel fold the strip locally. Pressing Goals keeps it open until
##   one of them opens again. The pinned checklist and dismissed goals keep their usual behaviour.
## - After day 2 the strip folds to the same "Goals" button by itself, once per world (playfix-1222): pressing it
##   opens the cards, and in that world they never fold by themselves again (UiPrefs.goals_open).
## - An active goal: a small pinned checklist, the next missing step highlighted; its x drops the goal.
## - Ignoring goals is fine: nothing here ever blocks play.
## Placement: the left column under the clock card, under the Controls card while that is up, under the STORAGE
## FULL banner when it reaches the column, and above the bottom cluster and the menu bar; when it does not fit it
## waits (hidden) until it does. Open side panels are never covered (lane army-ui-pvp): with Build mode's picker
## docked on the left the column moves right of it (the checklist stays readable while building), and a right-docked
## panel (the building panel, the minimap) that reaches the column takes its room away like the menu bar does.
## Layer 7: over the clock HUD (6), under the toasts and menus (10), so a toast is
## never covered. Hidden under every modal (main._modal()), the title screen and after a lost game.
## Attached by game/alerts.gd (the done-alerts view, which also raises the "Goal complete" toast and chime).
## Lane simp-b (simplicity review item 4): after the charter, a "Your first steps" card heads the column (set a tax
## rate, hire a works crew, open the market), each step ticked from the sim's own state (first_steps), never a
## command of its own; it stays up to FIRST_DAYS economy days, its x hides it, and once every step is ticked it shows
## "done" for first_done_s and goes.

const GameTheme = preload("res://ui/game_theme.gd")
const EUI = preload("res://ui/econ/econ_ui.gd")
const Goals = preload("res://sim/goals.gd")
const Commands = preload("res://sim/commands.gd")
const MeView = preload("res://game/me_view.gd")
const Charter = preload("res://sim/charter.gd")
const DE = preload("res://sim/econ/defs_econ.gd")

const REFRESH_S := 0.25
const CARD_TEXT_W := 150.0                   # art px: the wrap width of a card's lines
const GAP := 3.0                             # art px between this and its neighbours
const NEXT_COL := Color(0.62, 0.30, 0.04)    # the next missing step (dark amber on the parchment)
const DESC_COL := Color(0.20, 0.16, 0.20, 0.85)
const HOLD_S := 2.0                          # after a click, wait this long for the command to land
const DESC_GAP := 5.0                        # art px between a card's description and its steps line
const HEAD_PAD := 0.45                       # the "Choose a goal" header keeps this share of the panel's top/bottom pad
const FOLD_DAY := 3                          # the unchosen cards fold by themselves from this day on
const FIRST_TITLE := "Your first steps"
const FIRST_DAYS := 30                       # economy days after the charter the first-steps card may stay up
const FIRST_TAX := "Set a tax rate: %s, Taxes & levers"
const FIRST_CREW := "Hire a works crew: Government (G), Works crew"
const FIRST_MARKET := "Open the market: the first goods sold for %s"

var main                                     # game/main.gd (sim, me, hud_survival, hud_colony, _modal)
var root: Control
var col: VBoxContainer                       # what is shown now (rebuilt when the signature changes)
var shown := ""                              # "strip", "check", "reopen", "wait", "panel" or "" (tests, shots)
var _next := "Goals"                         # the folded cards' button text: the next step (first-hour)
var wait_btn: Button                         # stands in for a held-back strip (lane goal-cards-2)
var backdrop: Control                        # the panel's click-outside catcher (lane goal-cards-4)
var compact_ok := true                       # shots set false to exercise the panel
var form := ""                               # how the strip is drawn: "" full, "compact" or "panel" (lane goal-cards-4)
var _full_size := Vector2.ZERO               # the full strip's size when last placed (compact goes back to full)
var offered: Array = []                      # card ids in the strip
var placed := Rect2()                        # the column's screen rect while shown
var auto_refresh := true                     # tests and shots refresh by hand
var _sig := ""
var _t := 0.0
var _hold := 0.0
var _hold_sig := ""
var _open_views := 0
var _chip := Rect2()                         # the multiplayer chip where the column was last placed under it
var _command := Rect2()
var _line := Rect2()                         # the red line under the top bar, likewise (space-small-3)
var _collapsed := false
var _folded := false                         # the cards folded by themselves (after day 2, not opened since)
var _squeeze := false                        # ss1: a notice found no room (ui/hud.gd notice_squeezed): the strip waits as the button
var _opened: Array = []                      # stands in for main.prefs.goals_open where there are no prefs
var first_rows: Array = []                   # simp-b: the first-steps card's [text, done] rows while it shows
var first_hidden := false                    # its x was pressed (this game)
var first_done_s := 4.0                      # how long the all-ticked card stays before it goes
var _first_sim = null                        # the sim the memo below belongs to (a new or loaded game starts over)
var _first_done := {}                        # step index -> true once seen done (a ticked step stays ticked)
var _first_open := false                     # a step was seen unticked (an old town loaded all done never shows it)
var _first_all_ms := -1                      # when every step was first seen ticked
var _first_over := false
var _first_only := false                     # no room for the first steps and the goals: the first steps show alone

static func attach(m: Node) -> CanvasLayer:
	var g: CanvasLayer = load("res://ui/goal_cards.gd").new()
	g.main = m
	m.add_child(g)
	# Citizen hovers above the strip (7), below the modal choice (9).
	var tip := m.get_node_or_null(^"CitizenTip") as CanvasLayer
	if tip != null:
		tip.layer = 8
	return g

func _init() -> void:
	layer = 7
	name = "GoalCards"
	process_mode = Node.PROCESS_MODE_ALWAYS
	root = Control.new()
	root.name = "GoalRoot"
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(root)
	col = VBoxContainer.new()
	col.name = "GoalColumn"
	col.mouse_filter = Control.MOUSE_FILTER_IGNORE
	backdrop = Control.new()
	backdrop.name = "GoalBackdrop"
	backdrop.set_anchors_preset(Control.PRESET_FULL_RECT)
	backdrop.mouse_filter = Control.MOUSE_FILTER_STOP
	backdrop.visible = false
	backdrop.gui_input.connect(_on_backdrop)
	root.add_child(backdrop)
	root.add_child(col)
	col.visible = false
	set_process_input(false)
	wait_btn = _button("Goals", "A goal is waiting: show the goal cards", _on_wait)
	wait_btn.name = "GoalsWaiting"
	wait_btn.visible = false
	root.add_child(wait_btn)

func _ready() -> void:
	var scaler := GameTheme.apply(root)
	if scaler != null and scaler.has_signal("rescaled"):
		scaler.rescaled.connect(func(_s): _sig = ""; _full_size = Vector2.ZERO)

func _process(delta: float) -> void:
	if not auto_refresh:
		return
	if _hold > 0.0:
		_hold -= delta
	_t += delta
	if _t < REFRESH_S and not _stale():
		return
	_t = 0.0
	refresh()

## Something the column stands clear of changed: refresh now, not at the next beat. (The multiplayer chip grew over
## the cards when "Waiting for ..." turned back into "Hosting: invite code ...", for up to REFRESH_S; the Goals button lay
## over the first letters of a fresh "No food left ..." as long.)
func _stale() -> bool:
	return _view_mask() != _open_views or _chip_rect() != _chip or _command_rect() != _command or _line_rect() != _line \
		or _notice_squeezed() != _squeeze

## ss1: the notice on screen found no room for itself (320x568: the ship hint stayed hidden under the open chooser and
## the map). The choosing strip then shows the small "Goals" button until that notice is over, as it did before the
## clock card lost its empty line (90c08f380) and the strip began to fit there.
func _notice_squeezed() -> bool:
	var hud = main.get("hud") if main != null else null
	return hud != null and is_instance_valid(hud) and hud.has_method("notice_squeezed") and bool(hud.notice_squeezed())

# ---- state ----

func _player():
	var s = main.sim
	var me := int(main.me) if "me" in main else 0
	return MeView.player(s, me) if MeView.is_mp(s) else s.players[0]

func _my_colony():
	return _player().colony if "players" in main.sim else main.sim.colony   # (a test's stand-in sim has no players)

func _hidden_now() -> bool:
	if main == null or main.sim == null or _my_colony() == null:
		return true
	if "hud_hidden" in main and bool(main.hud_hidden):
		return true                              # F1 hides the HUD: the cards and checklist go with it (clean shots)
	if "playing" in main and not main.playing:
		return true
	if "title" in main and main.title != null and main.title.visible:
		return true
	if main.has_method("_modal") and main._modal():
		return true
	var hud = main.get("hud")
	if hud != null and is_instance_valid(hud) and hud.has_method("colour_card_up") and hud.colour_card_up():
		return true                              # simp-a 7: the "You are Ana, blue" card first, then the goals
	var hs = main.hud_survival if "hud_survival" in main else null
	if hs != null and is_instance_valid(hs) and hs.away_card != null and hs.away_card.visible:
		return true                              # "While you were away" first too: on a phone the column covered it
	return bool(_player().defeated)

## Separate bits catch a switch between tools or a building panel opening over Build.
func _view_mask() -> int:
	if main == null:
		return 0
	var bm = main.get("build_mode")
	var cmd = main.get("command")
	var hc = main.get("hud_colony")
	var mask := 0
	if bm != null and bm.active:
		mask |= 1
	if cmd != null and cmd.active:
		mask |= 2
	if hc != null and hc.panel != null and hc.panel.is_visible_in_tree():
		mask |= 4
	return mask

## Re-read the goal state; rebuild the column only when what it shows changed, then place it.
func refresh() -> void:
	var views := _view_mask()
	if views == 0 or (views & ~_open_views) != 0:
		_collapsed = views != 0
	_open_views = views
	_chip = _chip_rect()
	_command = _command_rect()
	_line = _line_rect()
	_squeeze = _notice_squeezed()
	if _hidden_now():
		_show("")
		return
	var p = _player()
	var g = p.goals
	var c = p.colony
	var mode := ""
	offered = []
	if g.active != "":
		mode = "check"
	elif g.dismissed:
		mode = "reopen"
	else:
		offered = g.offer(c, int(p.pid))
		mode = "strip" if not offered.is_empty() else ""
	if mode != "strip":
		form = ""                                # the choice is over (picked, hidden or nothing offered)
	elif form == "panel":
		mode = "panel"
	_folded = _folds() and mode == "strip"
	# first-hour: the folded button names the next step ("Next: sawmill"), so nobody has to open it to know.
	_next = "Goals"
	if _folded:
		var st: Array = g.first_open(c, String(offered[0]))
		if not st.is_empty():
			_next = "Next: " + Goals.step_short(st)
	if wait_btn.text != _next:
		wait_btn.text = _next
	var sig := "%s|%s|%d|%s|%s" % [mode, form, GameTheme.ui_scale, g.active, ",".join(PackedStringArray(offered))]
	if mode == "check":
		for row: Array in g.checklist(c):      # one pass over the buildings (sim/goals.gd count_kinds)
			sig += "|%d%d/%d" % [int(row[0]), int(row[1]), int(row[2])]
	first_rows = _first_rows(c) if mode != "panel" else []
	if first_rows.is_empty():
		_first_only = false
	else:
		if mode == "" or _first_only or _folded:
			mode = "first"                       # (with too little room for both, the goals wait under them)
			offered = []
		sig += "|first|" + _next if _folded else "|first"
		for r: Array in first_rows:
			sig += "1" if bool(r[1]) else "0"
	if _hold > 0.0 and sig == _hold_sig:
		_show("")                                # the click's command has not landed yet
		return
	_hold = 0.0
	if sig != _sig:
		if _sig != "" and EUI.held(col):
			return                               # a held button keeps its card; the next look asks again
		_sig = sig
		_build(mode, g, c)
	_show("wait" if ((_collapsed or _folded) and mode in ["strip", "panel"]) or (_squeeze and mode == "strip") else mode)
	if mode != "":
		_place()

## The world's key in the prefs: its folder name, or the seed (a friend's side of a multiplayer world has no folder).
func _world_key() -> String:
	var id := String(main.world_id) if "world_id" in main else ""
	return id if id != "" else "seed_%d" % int(main.sim.seed)

func _opened_worlds() -> Array:
	var p = main.get("prefs")
	return p.goals_open if p != null and "goals_open" in p else _opened

## Unchosen cards fold by themselves after day 2 until they are opened once. A world still in its first days starts
## over (a new world on an old seed).
func _folds() -> bool:
	var key := _world_key()
	var open := _opened_worlds()
	if int(main.sim.day) >= FOLD_DAY:
		return not key in open
	if key in open:
		open.erase(key)
		_save_opened()
	return false

## He asked for the cards himself: in this world they stay open from now on.
func _keep_open() -> void:
	if int(main.sim.day) >= FOLD_DAY and not _world_key() in _opened_worlds():
		_opened_worlds().append(_world_key())
		_save_opened()

func _save_opened() -> void:
	var p = main.get("prefs")
	if p != null and p.has_method("save_cfg"):
		p.save_cfg()

func _show(mode: String) -> void:
	shown = mode
	col.visible = mode != "" and mode != "wait"
	wait_btn.visible = mode == "wait"
	var pan := mode == "panel"
	backdrop.visible = pan
	if layer != (9 if pan else 7):
		layer = 9 if pan else 7                  # the panel: over every HUD and screen card, under the toasts (10)
	if is_processing_input() != pan:
		set_process_input(pan)                   # Esc closes the panel; no input work otherwise
	if mode == "":
		placed = Rect2()

## The held-back strip's "Goals" button: an explicit ask, so the choice shows in this same refresh, whatever else is
## on screen. Put the Controls card away; still no room: the compact strip; still none: the centred panel.
func _on_wait() -> void:
	_collapsed = false
	_keep_open()
	var hs = main.hud_survival if "hud_survival" in main else null
	if hs != null and hs.has_method("close_help"):
		hs.close_help()
	for f: String in ["", "compact", "panel"]:
		if f == "compact" and not compact_ok:
			continue
		form = f
		_sig = ""
		_first_only = false
		refresh()
		if shown != "wait" and shown != "first":
			return

## The panel closes (Esc, a click outside) without hiding goals: the choice waits again (button or strip).
func _close_panel() -> void:
	form = ""
	_sig = ""
	refresh()

func _on_backdrop(e: InputEvent) -> void:
	if e is InputEventMouseButton and e.pressed and e.button_index in [MOUSE_BUTTON_LEFT, MOUSE_BUTTON_RIGHT, MOUSE_BUTTON_MIDDLE]:
		backdrop.accept_event()
		_close_panel()

func _input(e: InputEvent) -> void:
	if shown == "panel" and e is InputEventKey and e.pressed and not e.echo and e.physical_keycode == KEY_ESCAPE:
		get_viewport().set_input_as_handled()
		_close_panel()

# ---- building the column ----

func _build(mode: String, g, c) -> void:
	for ch in col.get_children():
		col.remove_child(ch)
		ch.queue_free()
	GameTheme.set_sep(col, int(GAP))
	if not first_rows.is_empty():
		_build_first(first_rows)
		if _folded:                              # the folded cards' button stands under the first steps
			var g_btn := _button(_next, "A goal is waiting: show the goal cards", _on_wait)
			g_btn.name = "GoalsUnder"
			g_btn.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
			col.add_child(g_btn)
	match mode:
		"strip", "panel": _build_strip(c)
		"check": _build_check(g, c)
		"reopen":
			var b := _button("Goals", "Choose a goal (goal cards)", func(): _keep_open(); _send(Commands.goal_op(_tick(), "show")))
			b.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
			col.add_child(b)
	col.reset_size()

## The cards: a column (form "" full, "compact" without descriptions) or, for the panel, one row of full cards.
func _build_strip(c) -> void:
	var head := _panel()
	var hb := HBoxContainer.new()
	hb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	head.add_child(hb)
	var t := _label(hb, "Choose a goal")
	t.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	t.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	hb.add_child(_button("x", "Hide goals (the Goals button brings them back)",
		func(): _send(Commands.goal_op(_tick(), "dismiss"))))
	col.add_child(head)
	_trim_pad(head)
	var holder: Container = col
	if form == "panel":
		head.name = "PanelHead"
		holder = HBoxContainer.new()
		holder.mouse_filter = Control.MOUSE_FILTER_IGNORE
		GameTheme.set_sep(holder, int(GAP))
		col.add_child(holder)
	for id in offered:
		var cd := Goals.card(id)
		var card := _panel()
		card.name = "Card_" + String(id)
		holder.add_child(card)                   # in the tree first: _wrap measures with the theme's pixel font
		var v := VBoxContainer.new()
		v.mouse_filter = Control.MOUSE_FILTER_IGNORE
		GameTheme.set_sep(v, 0)
		card.add_child(v)
		var row := HBoxContainer.new()
		row.mouse_filter = Control.MOUSE_FILTER_IGNORE
		v.add_child(row)
		var nm := _label(row, String(cd.name))
		nm.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		nm.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		var pick_id := String(id)
		row.add_child(_button("Choose", "Make this your goal", func(): _send(Commands.goal_pick(_tick(), pick_id))))
		if form != "compact":
			var d := _label(v, "")
			d.text = _wrap(d, String(cd.desc), GameTheme.px(CARD_TEXT_W))
			d.add_theme_color_override("font_color", DESC_COL)
			var gap := Control.new()
			gap.mouse_filter = Control.MOUSE_FILTER_IGNORE
			GameTheme.set_min(gap, Vector2(0, DESC_GAP))
			v.add_child(gap)
		var parts := PackedStringArray()
		for st in cd.steps:
			parts.append(Goals.step_text(st, c))
		var s := _label(v, "")
		s.text = _wrap(s, ", ".join(parts), GameTheme.px(CARD_TEXT_W))

func _build_check(g, c) -> void:
	var cd := Goals.card(g.active)
	var pan := _panel()
	pan.name = "Checklist"
	var v := VBoxContainer.new()
	v.mouse_filter = Control.MOUSE_FILTER_IGNORE
	GameTheme.set_sep(v, 0)
	pan.add_child(v)
	var hb := HBoxContainer.new()
	hb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	v.add_child(hb)
	var t := _label(hb, "Goal: " + String(cd.name))
	t.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	t.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	hb.add_child(_button("x", "Drop this goal (choose another any time)",
		func(): _send(Commands.goal_op(_tick(), "drop"))))
	var rows: Array = g.checklist(c)          # [met, have, need] per step, one pass over the buildings
	var nxt := -1
	for i in rows.size():
		if not rows[i][0]:
			nxt = i
			break
	for i in cd.steps.size():
		var st: Array = cd.steps[i]
		var met: bool = rows[i][0]
		var pr: Array = [rows[i][1], rows[i][2]]
		var txt := Goals.step_text(st, c)
		if not met and int(pr[1]) > 1:
			txt += " (%d/%d)" % [int(pr[0]), int(pr[1])]
		var l := _label(v, ("[x] " if met else ("> " if i == nxt else "[ ] ")) + txt)
		l.name = "Step%d" % i
		if met:
			l.modulate = Color(1, 1, 1, 0.55)
		elif i == nxt:
			l.add_theme_color_override("font_color", NEXT_COL)
	col.add_child(pan)

# ---- simp-b: the first steps after the charter ----

## The steps after the charter as [text, done] rows from the colony's own state; [] before the charter and from
## FIRST_DAYS economy days on. Tax: a tax rate set since the charter (government tax_q; the balanced start is not a
## set). Crew: someone on the works crew (citizens worlds only; other worlds have no crew). Market: goods sold
## for the town's money (today, yesterday or the sales average): the currency at work.
static func first_steps(c) -> Array:
	if c == null or not Charter.chartered(c):
		return []
	var e = c.econ
	if int(e.h) / DE.HOURS_PER_DAY >= FIRST_DAYS:
		return []
	var cit: bool = Charter.citizens_world(c)
	var gov = e.gov
	# fs-fix-ui 12: done = a rate was set (government.set_tax stamps tax_q), not "a rate differs from TAX_START": the
	# charter's balanced start (government.balanced_start) raises the income schedule without a set_tax.
	var tax := int(gov.tax_q) >= 0
	var sold := false
	var m = e.market
	for a in [m.sold_d, m.sold_pd, m.sales_ema]:
		for v in a:
			sold = sold or int(v) > 0
	var rows: Array = [[FIRST_TAX % ("Economy (Y)" if cit else "Economy menu (G)"), tax]]
	if cit:
		rows.append([FIRST_CREW, c.cit.crew_ids().size() > 0])
	rows.append([FIRST_MARKET % Charter.currency_name(c), sold])
	return rows

## first_steps with the memo: a ticked step stays ticked; all ticked shows first_done_s then the card goes for good.
func _first_rows(c) -> Array:
	if main.sim != _first_sim:
		_first_sim = main.sim
		_first_done = {}
		_first_open = false
		_first_all_ms = -1
		_first_over = false
		first_hidden = false
	if _first_over or first_hidden:
		return []
	var rows := first_steps(c)
	var all := not rows.is_empty()
	for i in rows.size():
		if bool(rows[i][1]):
			_first_done[i] = true
		rows[i][1] = _first_done.has(i)
		all = all and bool(rows[i][1])
	if rows.is_empty():
		return []
	if not all:
		_first_open = true
		_first_all_ms = -1
		return rows
	if not _first_open:
		_first_over = true                       # loaded or found already done: nothing to tell
		return []
	if _first_all_ms < 0:
		_first_all_ms = Time.get_ticks_msec()  # the all-ticked card shows at least once
		return rows
	if Time.get_ticks_msec() - _first_all_ms >= int(first_done_s * 1000.0):
		_first_over = true
		return []
	return rows

func hide_first() -> void:
	first_hidden = true
	_sig = ""
	refresh()

## One step left: the text of that step for its small line (without the page inside the window; the tip has it all).
static func first_line(rows: Array) -> String:
	var left: Array = rows.filter(func(r): return not bool(r[1]))
	return String(left[0][0]).get_slice(", ", 0) if left.size() == 1 else ""

## words-1222: the card for a single step that is left (or for "done") is one small line, not the whole list.
func _build_first_line(rows: Array) -> void:
	var nxt := -1
	for i in rows.size():
		if not bool(rows[i][1]):
			nxt = i
	var pan := _panel()
	pan.name = "FirstSteps"
	col.add_child(pan)
	_trim_pad(pan)
	var hb := HBoxContainer.new()
	hb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	pan.add_child(hb)
	var l := _label(hb, "")
	l.name = "FirstTitle" if nxt < 0 else "First%d" % nxt
	l.text = FIRST_TITLE + ": done" if nxt < 0 else _wrap(l, "> " + first_line(rows), GameTheme.px(CARD_TEXT_W))
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	l.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	if nxt >= 0:
		l.add_theme_color_override("font_color", NEXT_COL)
		pan.tooltip_text = String(rows[nxt][0])
	var x := _button("x", "Hide this step (it ticks off by itself)", hide_first)
	x.name = "FirstHide"
	hb.add_child(x)

func _build_first(rows: Array) -> void:
	if rows.filter(func(r): return not bool(r[1])).size() <= 1:
		_build_first_line(rows)
		return
	var pan := _panel()
	pan.name = "FirstSteps"
	col.add_child(pan)                           # in the tree first: _wrap measures with the theme's pixel font
	var v := VBoxContainer.new()
	v.mouse_filter = Control.MOUSE_FILTER_IGNORE
	GameTheme.set_sep(v, 0)
	pan.add_child(v)
	var hb := HBoxContainer.new()
	hb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	v.add_child(hb)
	var nxt := -1
	for i in rows.size():
		if not bool(rows[i][1]):
			nxt = i
			break
	var t := _label(hb, FIRST_TITLE + (": done" if nxt < 0 else ""))
	t.name = "FirstTitle"
	t.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	t.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var x := _button("x", "Hide these steps (they tick off by themselves as you go)", hide_first)
	x.name = "FirstHide"
	hb.add_child(x)
	for i in rows.size():
		var met := bool(rows[i][1])
		var l := _label(v, "")
		l.name = "First%d" % i
		l.text = _wrap(l, ("[x] " if met else ("> " if i == nxt else "[ ] ")) + String(rows[i][0]), GameTheme.px(CARD_TEXT_W))
		if met:
			l.modulate = Color(1, 1, 1, 0.55)
		elif i == nxt:
			l.add_theme_color_override("font_color", NEXT_COL)

## A panel with less top/bottom padding (the "Choose a goal" header: one line, no tall empty middle). In the tree
## first, so the theme's stylebox is the one copied.
static func _trim_pad(p: PanelContainer) -> void:
	var sb: StyleBox = p.get_theme_stylebox(&"panel")
	if sb == null:
		return
	var s2: StyleBox = sb.duplicate()
	s2.set_content_margin(SIDE_TOP, roundf(sb.get_content_margin(SIDE_TOP) * HEAD_PAD))
	s2.set_content_margin(SIDE_BOTTOM, roundf(sb.get_content_margin(SIDE_BOTTOM) * HEAD_PAD))
	p.add_theme_stylebox_override(&"panel", s2)

func _panel() -> PanelContainer:
	var p := PanelContainer.new()
	p.theme_type_variation = &"GamePanel"
	p.mouse_filter = Control.MOUSE_FILTER_STOP     # clicks on a card never reach the world
	return p

func _label(parent: Node, text: String) -> Label:
	var l := Label.new()
	GameTheme.set_font(l, 1)
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	l.text = text
	parent.add_child(l)
	return l

func _button(text: String, tip: String, f: Callable) -> Button:
	var b := Button.new()
	b.text = text
	b.tooltip_text = tip
	b.focus_mode = Control.FOCUS_NONE
	b.theme_type_variation = &"GameButton"
	GameTheme.set_font(b, 1)
	b.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	b.pressed.connect(f)
	return b

## Word wrap by hand at `width` screen px (an autowrap Label asks for one word a line until a container gives it a
## width: see ui/survival_hud.gd _wrap).
static func _wrap(l: Label, text: String, width: float) -> String:
	var f := l.get_theme_font(&"font")
	if f == null or text == "":
		return text
	var fs := l.get_theme_font_size(&"font_size")
	var out := PackedStringArray()
	var line := ""
	for word: String in text.split(" "):
		var cand := word if line == "" else line + " " + word
		if line != "" and f.get_string_size(cand, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x > width:
			out.append(line)
			line = word
		else:
			line = cand
	if line != "":
		out.append(line)
	return "\n".join(out)

# ---- commands ----

func _tick() -> int:
	return int(main.sim.tick)

func _send(cmd: Dictionary) -> void:
	_hold = HOLD_S
	_hold_sig = _sig
	if main.has_method("_enqueue_ui_command"):
		main._enqueue_ui_command(cmd)
	else:
		main.sim.enqueue(cmd)
	_show("")

# ---- placement ----

## The left column: under the clock card, the Controls card and the banner (where they reach the column), above the
## bottom cluster and the menu bar. Not enough room: hidden until there is (a waiting strip: the "Goals" button).
## The panel: centred under everything above it (see _place_panel).
func _place() -> void:
	var k := GameTheme.ui_scale
	var view := root.size if root.size.x > 0.0 else Vector2(get_viewport().get_visible_rect().size)
	var column: Control = wait_btn if shown == "wait" else col
	var sz := column.get_combined_minimum_size()
	column.size = sz
	if shown == "panel":
		_place_panel(view, sz)
		return
	var sides := side_rects()
	var x := _clear_x(6.0 * k, sz.x, view, sides)
	# Moved right of a left side panel, the column can reach the centred toasts (a checklist at 1920x1080 with Build
	# open met "Shelter finished"), so it then starts under a toast it meets, like the centred panel does.
	var toast := x > 6.0 * k + 0.5
	# phone-hud: moved right of the open Build list on a phone, the column ran off the right edge. No width there = no
	# room, whatever the height: the small button if that fits, else hidden until the list closes.
	var off := toast and x + sz.x > view.x - 2.0 * k
	var room := _room(Rect2(x, 0.0, sz.x, view.y), view, toast, sides)
	var top := room.x
	var bottom := room.y
	if shown == "strip" and form == "":
		_full_size = sz
	elif shown == "strip" and form == "compact" and _full_size != Vector2.ZERO:
		# The compact strip goes back to the full one once that fits again (a few rect tests; rebuilt next refresh).
		var fr := _room(Rect2(x, 0.0, _full_size.x, view.y), view, toast, sides)
		if fr.x + _full_size.y <= fr.y:
			form = ""
			_sig = ""
	if not off and top + sz.y > bottom and not first_rows.is_empty() and shown != "first" and not _first_only:
		_first_only = true                       # simp-b: the first steps alone, rather than the column hidden
		_sig = ""
		refresh()
		return
	if not off and top + sz.y > bottom and shown == "strip" and form == "" and compact_ok:
		form = "compact"                         # a little short (storm lines on the clock card, the hosting chip):
		_sig = ""                                # the same three cards without their descriptions, not a lone button
		refresh()
		return
	if off or top + sz.y > bottom:
		# No room now (the Controls card is up on a small screen): a waiting strip shows the small "Goals" button
		# in its place; anything else waits hidden.
		var bs := wait_btn.get_combined_minimum_size()
		if bs.x > sz.x:   # (the button is narrower than the strip as a rule; re-check its own room when not)
			var br := _room(Rect2(x, 0.0, bs.x, view.y), view, toast, sides)
			top = br.x
			bottom = br.y
		if shown == "strip" and top + bs.y <= bottom and not (toast and x + bs.x > view.x - 2.0 * k):
			_show("wait")
			wait_btn.size = bs
			wait_btn.position = Vector2(x, top)
			placed = Rect2(wait_btn.position, bs)
		else:
			_show("")
		return
	column.position = Vector2(x, top)
	placed = Rect2(column.position, sz)

## Vector2(top, bottom) of the free room for a column over `span`'s x range: under the clock card, the Controls card,
## the banner and the res bar where they meet it, above the bottom cluster and the menu bar (and, for the panel,
## under a toast too). An open side panel that still meets the span (a right-docked one on a narrow window) takes the
## room on its side of the middle: one in the lower half ends the room above it, one in the upper half starts it below.
func _room(span: Rect2, view: Vector2, toast: bool, sides: Array = []) -> Vector2:
	var k := GameTheme.ui_scale
	var top := 4.0 * k
	var bottom := view.y - 4.0 * k
	var hs = main.hud_survival if "hud_survival" in main else null
	if hs != null:
		for r: Rect2 in [hs.card_rect(), hs.help_rect(), hs.banner_rect()]:
			if r.has_area() and _cols_meet(r, span):
				top = maxf(top, r.end.y + GAP * k)
	var hc = main.hud_colony if "hud_colony" in main else null
	if hc != null:
		# (piece by piece: one box round the whole cluster took the F slot's column up to the health bar's row, and
		# the three cards folded away whenever something was in the F slot)
		for r: Rect2 in hc.bottom_rects() + [hc.menu_bar_rect()]:
			if r.has_area() and _cols_meet(r, span):
				bottom = minf(bottom, r.position.y - GAP * k)
		if hc.top_rect().has_area() and _cols_meet(hc.top_rect(), span):
			top = maxf(top, hc.top_rect().end.y + GAP * k)
	if toast and "hud" in main and main.hud != null and main.hud.toast_box != null and main.hud.toast_box.visible:
		var t: Rect2 = main.hud.toast_box.get_global_rect()
		if t.has_area() and _cols_meet(t, span):
			top = maxf(top, t.end.y + GAP * k)
	# v0.2.3 polish3: under the MP hosting chip where they meet (393 wide: the chip, dropped under the minimap, sat
	# over "Daily bread"). Single player has no chip (empty rect): nothing changes there.
	var sc := _chip_rect()
	if sc.has_area() and _cols_meet(sc, span):
		top = maxf(top, sc.end.y + GAP * k)
	if _command.has_area() and _cols_meet(_command, span):
		top = maxf(top, _command.end.y + GAP * k)
	for r: Rect2 in sides + map_rects():
		if r.has_area() and _cols_meet(r, span) and r.end.y > top and r.position.y < bottom:
			if r.get_center().y > (top + bottom) * 0.5:
				bottom = minf(bottom, r.position.y - GAP * k)
			else:
				top = maxf(top, r.end.y + GAP * k)
	return Vector2(top, bottom)

func _command_rect() -> Rect2:
	if main != null and "hud" in main and main.hud != null and main.hud.has_method("_command_card_rect"):
		return main.hud._command_card_rect()
	return Rect2()

func _line_rect() -> Rect2:
	var hs = main.get("hud_survival") if main != null else null
	return hs.banner_rect() if hs != null and is_instance_valid(hs) else Rect2()

## The multiplayer chip ("Hosting: invite code ..."), empty in single player.
func _chip_rect() -> Rect2:
	if main != null and "hud" in main and main.hud != null and main.hud.has_method("session_chip_rect"):
		return main.hud.session_chip_rect()
	return Rect2()

## The open side panels the goal UI never covers, as screen rects: Build mode's docked picker (left edge, while the
## mode is on) and the colony HUD's right-docked panels (ui/colony_hud.gd side_rects: the open building panel, the
## minimap). Shots and tests read it too.
func side_rects() -> Array:
	var out: Array = []
	var bm = main.get("build_mode") if main != null else null
	if bm != null and bm.get("active") == true:
		var d = bm.get("dock")
		if d is Control and d.is_visible_in_tree():
			out.append(d.get_global_rect())
	var hc = main.get("hud_colony") if main != null else null
	if hc != null and hc.has_method("side_rects"):
		out.append_array(hc.side_rects())
	return out

## The map screen's cards the goal UI never covers (lane v021-mcpolish): the "banner_dodge" group (the army panel, the
## waypoint list) and the squad chip strip, as screen rects. _room stacks the column above/below them like the side
## panels; with no room left a waiting strip shows the small "Goals" button. Empty off the map. Shots read it too.
func map_rects() -> Array:
	var out: Array = []
	if main == null or not is_inside_tree():
		return out
	for n in get_tree().get_nodes_in_group(&"banner_dodge"):
		if n is Control and n.is_visible_in_tree():
			out.append((n as Control).get_global_rect())
	var sc = main.get("squad_chips")
	if sc != null and is_instance_valid(sc) and sc.get("_row") is Control and (sc._row as Control).is_visible_in_tree():
		out.append((sc._row as Control).get_global_rect())
	return out

## The column's left edge: x0, moved right past every open LEFT side panel (its middle in the screen's left half)
## that its x range meets. Right-docked panels are left to _room.
static func _clear_x(x0: float, w: float, view: Vector2, sides: Array) -> float:
	var x := x0
	for _pass in sides.size():
		var moved := false
		for r: Rect2 in sides:
			if r.has_area() and r.get_center().x < view.x * 0.5 and r.position.x < x + w and r.end.x > x:
				x = r.end.x + GAP * GameTheme.ui_scale
				moved = true
		if not moved:
			break
	return x

## The free x range between the open left and right side panels (the whole width when none is open).
static func _free_span(view: Vector2, sides: Array) -> Vector2:
	var a := 0.0
	var b := view.x
	for r: Rect2 in sides:
		if not r.has_area():
			continue
		if r.get_center().x < view.x * 0.5:
			a = maxf(a, r.end.x + GAP * GameTheme.ui_scale)
		else:
			b = minf(b, r.position.x - GAP * GameTheme.ui_scale)
	return Vector2(a, b)

## The "Choose a goal" panel: centred across the screen, under the banner (never over its text), the clock card, the
## res bar and a toast; centred in the room above the bottom cluster when it fits there, else straight under the
## top things (it sits above the HUD layers, so it may reach over the bottom cluster on a tiny window). With side panels
## open it is centred in the free width between them when it fits there.
func _place_panel(view: Vector2, sz: Vector2) -> void:
	var sides := side_rects()
	var x := maxf(0.0, floorf((view.x - sz.x) * 0.5))
	var free := _free_span(view, sides)
	if free.y - free.x >= sz.x:   # centred between the open side panels (Build mode's picker) when it fits there
		x = floorf(free.x + (free.y - free.x - sz.x) * 0.5)
	var room := _room(Rect2(x, 0.0, sz.x, view.y), view, true, sides)
	var y := room.x
	if room.x + sz.y <= room.y:
		y = floorf(room.x + (room.y - room.x - sz.y) * 0.5)
	col.position = Vector2(x, y)
	placed = Rect2(col.position, sz)

static func _cols_meet(r: Rect2, span: Rect2) -> bool:
	return r.position.x < span.end.x and r.end.x > span.position.x
