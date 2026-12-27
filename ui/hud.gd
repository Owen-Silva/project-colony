extends CanvasLayer
## Screen-space UI: F3 debug overlay, status line (speed/pause/toasts) and the Esc pause menu
## (Resume / Options / Save & Quit to Title) with the planet's name and a controls reference.
## Pausing the sim while the menu is open is main.gd's job (it owns the commands).

signal quit_to_title
signal stop_and_leave               # v021-mp-menu: the admin of a server: stop it for everyone, then leave
signal resume_pressed

const SettingsRes = preload("res://ui/settings.gd")
const EconUi = preload("res://ui/econ/econ_ui.gd")
const GameTheme = preload("res://ui/game_theme.gd")
const SurvivalHud = preload("res://ui/survival_hud.gd")
const PlayersPanel = preload("res://ui/players_panel.gd")   # lane mp-ui-s4: multiplayer players list
const PlayersChip = preload("res://ui/players_chip.gd")
const TabList = preload("res://ui/tab_list.gd")
const OPTIONS_PATH := "res://ui/options_panel.gd"

var settings
var prefs                        # ui/ui_prefs.gd (title-screen pick), set by main
var root: Control
var debug_label: Label
var status_label: Label
var panel: PanelContainer        # the pause menu
var options: Control             # ui/options_panel.gd (null if missing)
var planet_label: Label
var _resume: Button
## Lane mp-quit-polish-hud: the pause menu's title ("Paused" alone; "Menu" + _menu_note in multiplayer, where the
## world keeps running). Set when the menu opens, never per frame.
const MENU_TITLE_SP := "Paused"
const MENU_TITLE_MP := "Menu"
const MENU_NOTE_MP := "The world keeps running in multiplayer."
var menu_title: Label
## v021-mp-menu: who I am in this world: main sets menu_role (-> "sp", "host", "admin" of a server, "guest") and
## quit_guard (true = it asked first, e.g. the host's "N players are in this world": the menu stays open under it).
const QUIT_SP := "Save & Quit to Title"
const QUIT_GUEST := "Leave"
const QUIT_ADMIN := "Leave (server keeps running)"
const STOP_LEAVE := "Stop server & Leave"
var menu_role: Callable
var quit_guard: Callable
var quit_btn: Button
var stop_leave_btn: Button
var _menu_note: Label
var _toast := ""
var _clock_hud                     # ui/survival_hud.gd (found by card_rect()), for the toast
var _toast_until := 0
var toast_over := false           # lane v021-govfix G11: the toast sits on an open window's top edge (no free spot round it)
var toast_box: PanelContainer    # the toast ("Saved", "Loaded"...): a parchment bubble under the resource bar
var _toast_label: Label
var _toast_row: HBoxContainer    # _toast_label, then (roster news only) the coloured word labels
## lane news-said: messages wait their turn (news()); an answer to a press never does (toast()). Each has SAY_MS on
## screen; with more waiting than fit, less (never under SAY_LOW_MS), so the newest is up within SAY_LATE_MS.
const SAY_MS := 1200
const SAY_LOW_MS := 800
const SAY_LATE_MS := 4000
const SAY_MAX := 5               # more than this waiting: the oldest that is not important goes
const SAY_CAP := 8               # all of them important: the oldest goes at last (the message list still has it)
var _say: Array = []             # waiting, oldest first: [msg, parts, ms, important, ticks_msec it came]
var _toast_news: Array = []      # the entry on screen when it came through news() ([] = an answer, or nothing)
var _toast_from := 0             # since when the one on screen can be read
## qa-1210: a short card under the toast ("Stage 3 reached" + what it unlocked; "You are Ana, blue" on joining a
## shared world). Its own box so it never replaces a toast; hidden while a screen / F1 hides the badge.
const NOTICE_MS := 7000
## The notice card's title: a deep amber (GameTheme.AMBER is too pale on the cream tooltip card).
const NOTICE_TITLE_COL := Color(0.6, 0.33, 0.04)
const COLOR_WORDS := ["gold", "blue", "red", "green", "purple", "teal"]   # sim/player.gd COLORS, same order
var notice_box: PanelContainer
var notice_text := ""            # title + ": " + line of the last notice (tests, tools)
var _notice_title: Label
var _notice_line: Label
var _notice_head: HBoxContainer
var _notice_until := 0
var _notice_raw := ""               # the card's line before it was wrapped
## lane news-said: cards that wait for the one on screen (card()): war news. {title, line, button, act, ms}
const CARD_MIN_MS := 4000
var _cards: Array = []
var _card := {}                     # the one on screen when it came through card() ({} = a plain notice)
var _notice_from := 0               # since when the one on screen can be read
var _notice_btn: Button
var _you_shown := 0              # the session id the "You are" card was shown for
var _colony_hud                  # sibling ui/colony_hud.gd (found under the same parent): its bars' rects
var _screen_nodes: Array = []    # siblings with a `root` + `panel` (full-screen windows), rescanned on child-count change
var _screen_scan := -1
var more_screens: Array = []     # windows that are no siblings: the space screens (game/space_ui.gd). News waits for them
var alarm_screens: Array = []    # those and the page of the fight in orbit: the alarm card of an attacked town stands over them
const TOAST_WAIT_MS := 1500      # a toast held back by a window that fills the screen shows this long after it closes
# lane mp-ui-s4: multiplayer only. The chip ("<n>/6 online" + colour dots) under the status badge opens the Players
# panel; join / leave / removed toasts come from roster diffs. Single player: no session, so none of it shows.
const ROSTER_POLL_MS := 1000     # backstop for a session that does not emit roster_changed (clients): signature only
var players_chip                 # ui/players_chip.gd
var letters_button = null        # lane letters-ui: ui/letters/letters_button.gd, adopted in multiplayer only (left of the chip)
var tab_list                     # ui/tab_list.gd (hold Tab, or backtick too, for the players list with ping; lanes ping-list, mp-ux)
var players_panel                # ui/players_panel.gd (shared with the People screen, group "players_panel")
var _sess = null                 # the session the chip follows (null = single player)
var _sess_id := 0
var _sess_forced := false        # tests / tools: bind_session() wins over the live lookup
var _seen := {}                  # pid -> [name, online, banned] at the last roster (for the toasts)
var _seen_sig := ""
var _roster_poll_at := 0

func _ready() -> void:
	layer = 10
	root = Control.new()
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var scaler := GameTheme.apply(root)
	scaler.rescaled.connect(func(_s): _layout())
	add_child(root)
	debug_label = _label(Vector2.ZERO)
	debug_label.visible = false
	status_label = _label(Vector2.ZERO)
	status_label.set_anchors_preset(Control.PRESET_TOP_RIGHT)
	status_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	status_label.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	# v0.2.3 polish3: the badge grows left as its words change ("Zoom 2x", "PAUSED"): at 320 wide it then ran into the
	# session chip on the line below the minimap. Re-place the chip only when the two actually meet.
	status_label.item_rect_changed.connect(_on_status_rect)
	status_label.visibility_changed.connect(_on_status_rect)
	_build_menu()
	_build_toast()
	players_chip = PlayersChip.new()
	root.add_child(players_chip)
	root.move_child(players_chip, panel.get_index())   # v021-fixup: under the pause menu, never drawn over it
	players_chip.pressed.connect(open_players)
	tab_list = TabList.new()
	tab_list.hud = self
	root.add_child(tab_list)
	_layout()
	if ResourceLoader.exists(OPTIONS_PATH):
		options = load(OPTIONS_PATH).new()
		options.visible = false
		root.add_child(options)
		options.set_anchors_and_offsets_preset(Control.PRESET_CENTER, Control.PRESET_MODE_MINSIZE)
		options.grow_horizontal = Control.GROW_DIRECTION_BOTH
		options.grow_vertical = Control.GROW_DIRECTION_BOTH
		if options.has_signal("closed"):
			options.closed.connect(close_options)
		# polish item 4: the panel changes height (Credits expanded, the Sound page): place it again, on change only
		options.minimum_size_changed.connect(_place_menu)

## Code-placed labels, in art px (re-run when the window's ui scale changes).
func _layout() -> void:
	var k := GameTheme.ui_scale
	debug_label.position = Vector2(4, 85) * k      # below the clock card
	var right := -4.0 * k if _status_right < 0.0 else _status_right - root.size.x
	status_label.offset_left = right                # anchored top-right, grows left from here
	status_label.offset_right = right
	var top := 3.0 * k if _status_below < 0.0 else _status_below + 2.0 * k
	status_label.offset_top = top
	status_label.offset_bottom = top
	_place_chip()                                   # (first: the session chip keeps clear of it)
	_place_session_line()
	_place_menu()
	_place_toast()

## The badge sits under a top-right box (main's minimap: its bottom edge in px), or at the top when y < 0.
## At 1080p the minimap is 36 px from the top and the 3x badge text is taller than that: they overlapped.
var _status_below := -1.0
func set_status_below(y: float) -> void:
	if y == _status_below:
		return
	_status_below = y
	_layout()

## While the building panel is open the badge right-aligns to x (the panel's left edge minus a gap, so it never
## draws inside the panel; toasts keep showing there); x < 0 = back at the right edge. Acts on change only.
var _status_right := -1.0
func set_status_right(x: float) -> void:
	if x == _status_right:
		return
	_status_right = x
	_layout()

## The badge is on layer 10, above the full screens (layer 8: inventory, storage, overview, tech), so it hides while a
## reason is on: "f1" (main), one per open screen (main hooks each screen root's visibility_changed). Acts on change only.
var _status_off := {}
func status_off(reason: String, off: bool) -> void:
	if off == _status_off.has(reason):
		return
	if off:
		_status_off[reason] = true
	else:
		_status_off.erase(reason)
	status_label.visible = _status_off.is_empty()
	_chip_visible()

func _label(pos: Vector2) -> Label:
	var l := Label.new()
	l.theme_type_variation = &"HudLabel"        # reads over the world
	l.position = pos
	GameTheme.set_font(l, 1)
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(l)
	return l

func _button(parent: Node, text: String, cb: Callable) -> Button:
	var b := Button.new()
	b.text = text
	b.theme_type_variation = &"GameButton"
	GameTheme.set_min(b, (Vector2(260, 40)) / 2.0)
	b.pressed.connect(cb)
	parent.add_child(b)
	return b

func _build_menu() -> void:
	panel = PanelContainer.new()
	panel.theme_type_variation = &"GamePanel"
	panel.visible = false
	root.add_child(panel)
	var h := HBoxContainer.new()
	GameTheme.set_sep(h, 11)
	panel.add_child(h)
	var v := VBoxContainer.new()
	GameTheme.set_sep(v, 5)
	h.add_child(v)
	var title := Label.new()
	title.text = MENU_TITLE_SP
	title.theme_type_variation = &"PanelTitle"
	GameTheme.set_font(title, 2)
	v.add_child(title)
	menu_title = title
	_menu_note = Label.new()                    # multiplayer only; wraps to the buttons' width (never widens the panel)
	_menu_note.text = MENU_NOTE_MP
	GameTheme.set_font(_menu_note, 1)
	GameTheme.set_min(_menu_note, Vector2(130, 0))
	_menu_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_menu_note.modulate = Color(1, 1, 1, 0.8)
	_menu_note.visible = false
	v.add_child(_menu_note)
	planet_label = Label.new()
	GameTheme.set_font(planet_label, 1)
	v.add_child(planet_label)
	_resume = _button(v, "Resume", func(): resume_pressed.emit())
	_button(v, "Options", open_options)
	quit_btn = _button(v, QUIT_SP, _quit_pressed)
	quit_btn.name = "QuitButton"
	stop_leave_btn = _button(v, STOP_LEAVE, func():
		panel.visible = false
		stop_and_leave.emit())
	stop_leave_btn.name = "StopLeaveButton"
	stop_leave_btn.visible = false
	# The controls list in two columns (QA run 1 V-18: one 26-line column made the panel ~275 art px tall, so at
	# 720p it covered the resource bar's third row; two columns halve that and it fits between the bars).
	for i in 2:
		var keys := Label.new()
		keys.name = "MenuKeys%d" % i
		GameTheme.set_font(keys, 1)
		keys.modulate = Color(1, 1, 1, 0.8)
		h.add_child(keys)
		_menu_keys.append(keys)
	_fill_menu_keys(false)
	panel.set_anchors_preset(Control.PRESET_TOP_LEFT)
	# the multiplayer note wraps (its height settles once it has a width): place the menu again, on change only
	panel.minimum_size_changed.connect(_place_menu)

## The pause menu / options panel: centred, but below the resource bar and above the bottom cluster (menu bar,
## pack box, health bar) when the centre would overlap them (the 3-row sandbox resource bar reached the centred
## panel). If the space between is too small it keeps clear of the menu bar first.
## play-fix 5: the same list as the Controls card, for the world you are in (it named slot 6 and P twice over).
func _fill_menu_keys(citizens: bool) -> void:
	var lines := ("Controls\n" + SurvivalHud.help_text(citizens, SurvivalHud.in_multi())).split("\n")
	var half := ceili(lines.size() / 2.0)
	_menu_keys[0].text = "\n".join(lines.slice(0, half))
	_menu_keys[1].text = "\n".join(lines.slice(half))

func _place_menu() -> void:
	if panel == null:
		return
	var view := _view()
	var k := GameTheme.ui_scale
	var lim := _bars()
	for p: Control in [panel, options]:
		if p == null or not p.visible:
			continue
		var sz := p.get_combined_minimum_size()
		var y := floorf((view.y - sz.y) * 0.5)
		var top: float = lim.x + 3 * k
		var bottom: float = lim.y - 3 * k
		if y < top:
			y = top
		if y + sz.y > bottom:
			y = bottom - sz.y
		if y < top and lim.z >= 0.0:            # no room between the clusters: keep the menu bar itself clear
			y = minf(top, lim.z - 3 * k - sz.y)
		p.set_anchors_preset(Control.PRESET_TOP_LEFT)
		p.position = Vector2(floorf((view.x - sz.x) * 0.5), maxf(y, 0.0))
		p.size = sz

func _view() -> Vector2:
	if root != null and root.size.y > 0.0:
		return root.size
	return get_viewport().get_visible_rect().size if is_inside_tree() else Vector2(1280, 720)

## (bottom of the top HUD row, top of the bottom cluster, top of the menu bar or -1) in screen px, from the
## sibling colony HUD (main's child like this one; looked up once). In multiplayer the top edge includes the session's
## status line strip under the resource bar (see _place_session_line).
func _bars() -> Vector3:
	var view := _view()
	var out := Vector3(0.0, view.y, -1.0)
	if _colony_hud == null or not is_instance_valid(_colony_hud):
		_colony_hud = null
		var par := get_parent()
		if par != null:
			for c in par.get_children():
				if c != self and c.has_method("top_rect") and c.has_method("bottom_rect"):
					_colony_hud = c
					break
	if _colony_hud != null:
		var t: Rect2 = _colony_hud.top_rect()
		if t.has_area():
			out.x = t.end.y
		var b: Rect2 = _colony_hud.bottom_rect()
		if b.has_area():
			out.y = b.position.y
		var mb: Rect2 = _colony_hud.menu_bar_rect()
		if mb.has_area():
			out.z = mb.position.y
	if _line_h > 0.0:                           # multiplayer: the session's status line strip under the bar
		out.x = maxf(out.x, 0.0) + 2.0 * GameTheme.ui_scale + _line_h
	return out

## Lane mp-quit-polish-hud: the multiplayer status line ("Hosting: invite code ...", "Waiting for ...", "Your world
## fell out of step ...") is the session's own label (layer 18, above this HUD). It drew over the resource bar's first
## row; now this HUD puts it just under the bar, sized to the UI scale, and _bars() counts its strip so the toast,
## the notice card and the pause menu start under it. Runs on follow / resize / the bar changing height, never per
## frame. Single player (no session) or headless (no label): no strip.
var _line_h := 0.0
var _menu_keys: Array[Label] = []  # the pause menu's two columns of keys
var _line_y := -1.0               # where the line was last put (the bar's bottom): the bar's resize acts on change only
var _res_watch = null             # the resource bar whose `resized` we listen to

func _place_session_line() -> void:
	var s = _sess if is_instance_valid(_sess) else null
	if s == null or not s.has_method("place_line"):
		_line_h = 0.0
		return
	_line_h = 0.0
	var bar_bottom := maxf(_bars().x, 0.0)      # (with _line_h at 0: the bar's own bottom)
	_watch_res_bar()
	var k := GameTheme.ui_scale
	_line_y = bar_bottom
	# v0.2.3 polish3: the line is one of the HUD's own opaque chips (GameTooltip box, its ink and pixel font, like the
	# Letters and "N/6 online" chips), centred under the resource bar: the translucent strip let colonists' speech
	# bubbles (world labels, layer 2) read through it. Then kept clear of the HUD's other top controls (a narrow window).
	var th := GameTheme.get_theme()
	var box: StyleBox = th.get_stylebox(&"panel", &"GameTooltip") if th.has_stylebox(&"panel", &"GameTooltip") else null
	var ink: Color = th.get_color(&"font_color", &"TooltipLabel") if th.has_color(&"font_color", &"TooltipLabel") \
		else th.get_color(&"font_color", &"Label")
	var fnt: Font = th.get_font(&"font", &"TooltipLabel") if th.has_font(&"font", &"TooltipLabel") else null
	var fs: int = th.get_font_size(&"font_size", &"TooltipLabel") if th.has_font_size(&"font_size", &"TooltipLabel") \
		else 8 * k
	var bar := _res_rect()
	var cx := bar.get_center().x if bar.has_area() else -1.0
	var top := bar_bottom + 2.0 * k
	_line_h = float(s.place_line(top, fs, 0, box, ink, fnt, cx))
	var lab = s.get("_label")
	if not (lab is Control):
		return
	# Its words change (a player joins, "Waiting for ..."): its width does too, so place it again (on change only).
	if not (lab as Control).minimum_size_changed.is_connected(_on_line_size):
		(lab as Control).minimum_size_changed.connect(_on_line_size)
	_line_min = (lab as Control).get_combined_minimum_size()
	if _line_h <= 0.0 or not (lab as Control).visible:
		return
	var r := Rect2((lab as Control).position, (lab as Control).size)
	var avoid: Array = session_line_avoid().filter(func(o: Rect2) -> bool: return o.has_area())
	var view_w := _view().x
	var moved := false
	# A narrow window (320 wide): the bar's centre is right of the screen's, so a centred chip ran off the right edge.
	# Keep it on screen first (a no-op at desktop sizes), then dodge.
	var on_x := clampf(r.position.x, 4.0 * k, maxf(view_w - 4.0 * k - r.size.x, 4.0 * k))
	if on_x != r.position.x:
		r.position.x = on_x
		moved = true
	for _pass in 6:
		var hit := Rect2()
		for o: Rect2 in avoid:
			if o.grow(k).intersects(r):
				hit = o
				break
		if not hit.has_area():
			break
		moved = true
		# Slide along the line past it (away from its side of the screen), else drop under it.
		var slid := r
		slid.position.x = hit.end.x + 2.0 * k if hit.get_center().x < view_w * 0.5 else hit.position.x - 2.0 * k - r.size.x
		var free := slid.position.x >= 4.0 * k and slid.end.x <= view_w - 4.0 * k
		for o: Rect2 in avoid:
			if free and o.grow(k).intersects(slid):
				free = false
		if free:
			r = slid
		else:
			r.position.y = hit.end.y + 2.0 * k
	if moved:
		var h := float(s.place_line(r.position.y, fs, 0, box, ink, fnt, r.get_center().x))
		_line_h = r.position.y + h - top
	# simp-a 7: then off any open window (it sat on the letter dialog's "Write a letter" title): beside it on the same
	# row, else under it. The strip (_line_h) stays where it was, so the toast and the menus do not jump.
	var w := dodge_windows(r, window_rects(), view_w, k)
	# play-fix 2: under a window as big as the Build picker (E) at 1280x720 there is no free row above the menu bar.
	# The invite line steps aside until the window closes (the code is in the players list too); any other line
	# ("Waiting for ...") stays, just above the menu bar.
	var floor_y := _bars().z if _bars().z >= 0.0 else _view().y
	var squeezed := w.position.y > r.position.y and w.end.y > floor_y
	(lab as Control).modulate.a = 0.0 if squeezed and String(lab.get("text")).begins_with("Hosting:") else 1.0
	if squeezed:
		w.position.y = floor_y - w.size.y
	if w != r:
		s.place_line(w.position.y, fs, 0, box, ink, fnt, w.get_center().x)

## simp-a 7: windows the session line keeps off while they show (the letters write dialog and mailbox panels, handed
## over by ui/letters/letters_ui.gd). Their opening, closing and resizing places the line again (on change only).
var _windows: Array = []
var _win_queued := false

func add_window(p: Control) -> void:
	if p == null or _windows.has(p):
		return
	_windows.append(p)
	p.resized.connect(_on_window)
	p.visibility_changed.connect(_on_window)

func _on_window() -> void:
	if _win_queued:
		return
	_win_queued = true
	_window_replace.call_deferred()

func _window_replace() -> void:
	_win_queued = false
	_place_session_line()

## The shown windows' screen rects.
func window_rects() -> Array:
	var out: Array = []
	for p in _windows:
		if p is Control and is_instance_valid(p) and (p as Control).is_visible_in_tree():
			out.append((p as Control).get_global_rect())
	return out

## Where the line `r` goes to keep off the `wins` rects: left of a window on the same row, else right of it, else
## just under it. `r` itself when nothing is hit.
static func dodge_windows(r: Rect2, wins: Array, view_w: float, k: float) -> Rect2:
	for o in wins:
		if not (o is Rect2) or not (o as Rect2).has_area() or not (o as Rect2).grow(k).intersects(r):
			continue
		var left := r
		left.position.x = (o as Rect2).position.x - 2.0 * k - r.size.x
		var right := r
		right.position.x = (o as Rect2).end.x + 2.0 * k
		if left.position.x >= 4.0 * k:
			r = left
		elif right.end.x <= view_w - 4.0 * k:
			r = right
		else:
			r.position.y = (o as Rect2).end.y + 2.0 * k
	return r

var _line_min := Vector2.ZERO     # the session line's size when last placed (_on_line_size re-places on a new one)

## v0.2.3 polish3: the session chip's screen rect (empty in single player or while hidden): the goal cards start under it.
func session_chip_rect() -> Rect2:
	if _line_h <= 0.0:
		return Rect2()
	var lab = _sess.get("_label") if is_instance_valid(_sess) else null
	if lab is Control and (lab as Control).is_visible_in_tree():
		return (lab as Control).get_global_rect()
	return Rect2()

func _on_status_rect() -> void:
	if _line_h <= 0.0 or status_label == null or not status_label.is_visible_in_tree():
		return
	var lab = _sess.get("_label") if is_instance_valid(_sess) else null
	if lab is Control and (lab as Control).visible and status_label.get_global_rect().grow(GameTheme.ui_scale) \
			.intersects((lab as Control).get_global_rect()):
		_layout.call_deferred()

func _on_line_size() -> void:
	var lab = _sess.get("_label") if is_instance_valid(_sess) else null
	if lab is Control and (lab as Control).get_combined_minimum_size() != _line_min:
		_line_min = (lab as Control).get_combined_minimum_size()
		_layout.call_deferred()

## The resource bar's screen rect (the sibling colony HUD's top_rect; empty when none).
func _res_rect() -> Rect2:
	if _colony_hud != null and is_instance_valid(_colony_hud):
		return _colony_hud.top_rect()
	return Rect2()

## v0.2.3 polish3: the HUD's top controls the session chip never covers (screen rects, empty ones skipped by the
## caller): the planet card and the Controls card (survival HUD), the open right-docked panels and the speed badge
## (colony HUD), the players chip, the Letters button and the speed badge. QA (tools/qa/mp_real.gd) asserts against the same list.
func session_line_avoid() -> Array:
	var out: Array = []
	var par := get_parent()
	var hs = par.get("hud_survival") if par != null else null
	if hs != null and is_instance_valid(hs):
		if hs.has_method("card_rect"):
			out.append(hs.card_rect())
		if hs.has_method("help_rect"):
			out.append(hs.help_rect())
	if _colony_hud != null and is_instance_valid(_colony_hud):
		if _colony_hud.has_method("side_rects"):
			out.append_array(_colony_hud.side_rects())
	# (and the Speed / Zoom badge: at 393 / 320 wide it hangs under the minimap, on the chip's dropped line)
	for c in [players_chip, letters_button, status_label]:
		if c is Control and is_instance_valid(c) and (c as Control).is_visible_in_tree():
			out.append((c as Control).get_global_rect())
	return out

## Hook the resource bar's `resized` once (it grows a row as goods appear): the line follows it.
func _watch_res_bar() -> void:
	if _colony_hud == null or not is_instance_valid(_colony_hud):
		return
	var rb = _colony_hud.get("_res_bar")
	if not (rb is Control):
		return
	if is_instance_valid(_res_watch):
		if _res_watch == rb:
			return
		if (_res_watch as Control).resized.is_connected(_on_res_bar_resized):
			(_res_watch as Control).resized.disconnect(_on_res_bar_resized)
		if (_res_watch as Control).visibility_changed.is_connected(_on_res_bar_resized):
			(_res_watch as Control).visibility_changed.disconnect(_on_res_bar_resized)
		if (_res_watch as Control).item_rect_changed.is_connected(_on_res_bar_resized):
			(_res_watch as Control).item_rect_changed.disconnect(_on_res_bar_resized)
	_res_watch = rb
	(rb as Control).resized.connect(_on_res_bar_resized)
	# v021-fixup: the session is followed on the title, while the bar is hidden (no rect: the line went to the top
	# of the screen and stayed over the bar once the world showed). Showing the bar re-places the line too.
	(rb as Control).visibility_changed.connect(_on_res_bar_resized)
	# v0.2.3 polish3: at 320 wide the bar drops under the planet card at the same size (no `resized`): the chip was
	# left on the bar's old line, over it. A move re-places the line too (still only when the bottom edge changed).
	(rb as Control).item_rect_changed.connect(_on_res_bar_resized)

## The bar resizes when its numbers widen too: only a new bottom edge moves the line (one compare otherwise).
func _on_res_bar_resized() -> void:
	if _line_h <= 0.0 or _colony_hud == null or not is_instance_valid(_colony_hud):
		return
	var t: Rect2 = _colony_hud.top_rect()
	if t.has_area() and t.end.y != _line_y:
		_layout()

func menu_open() -> bool:
	return panel.visible or (options != null and options.visible)

func open_menu(planet: String = "") -> void:
	planet_label.text = ("Planet " + planet) if planet != "" else ""
	planet_label.visible = planet != ""
	var mp: bool = _live_session() != null      # single player: no session; multiplayer never pauses the world
	menu_title.text = MENU_TITLE_MP if mp else MENU_TITLE_SP
	_menu_note.visible = mp
	var role := role_now()
	quit_btn.text = QUIT_GUEST if role == "guest" else (QUIT_ADMIN if role == "admin" else QUIT_SP)
	stop_leave_btn.visible = role == "admin"
	_clock_card_rect()                # looks the survival HUD up once
	_fill_menu_keys(_clock_hud != null and bool(_clock_hud.get("citizens")))
	panel.visible = true
	_place_menu()
	_resume.grab_focus()

## "sp", "host", "admin" (of a server: it keeps running when I leave) or "guest" (main's menu_role; else from the session).
func role_now() -> String:
	if menu_role.is_valid():
		return String(menu_role.call())
	var s = _live_session()
	if s == null:
		return "sp"
	return "host" if String(s.get("role")) == "host" else "guest"

func _quit_pressed() -> void:
	if quit_guard.is_valid() and bool(quit_guard.call()):
		return
	panel.visible = false
	quit_to_title.emit()

func close_menu() -> void:
	panel.visible = false
	if options != null:
		options.visible = false

## Esc inside the menu goes back ONE layer: Options > Sound -> Options, Options -> the menu, the menu -> closed.
## Returns true if it closed the menu. (qa-1210: Esc on the Sound page closed all of Options.)
func back() -> bool:
	if options != null and options.visible:
		var sp = options.get("sound_page")
		if sp != null and is_instance_valid(sp) and sp.visible and options.has_method("show_sound_page"):
			options.show_sound_page(false)
			return false
		close_options()
		return false
	close_menu()
	return true

## Old name kept for scripts/tests: Esc opens, Esc again closes.
func toggle_panel() -> void:
	if menu_open():
		close_menu()
	else:
		open_menu()

func open_options() -> void:
	if options == null:
		toast("Options are not available")
		return
	options.settings = settings
	if "prefs" in options:
		options.prefs = prefs
	panel.visible = false
	options.visible = true
	if options.has_method("open"):
		options.open()
	_place_menu()

func close_options() -> void:
	if options != null:
		options.visible = false
	panel.visible = true
	_place_menu()
	_resume.grab_focus()

## QA run 1 V-13: the toast was a second line of the top-right badge, a tiny white word over the world. Now it is
## a parchment bubble (the hint bubble's GameTooltip style, pixel font) centred under the resource bar.
func _build_toast() -> void:
	toast_box = PanelContainer.new()
	toast_box.name = "Toast"
	toast_box.theme_type_variation = &"GameTooltip"
	toast_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	toast_box.visible = false
	toast_box.visibility_changed.connect(func():
		if not toast_box.visible:
			_desk_room(null, 0.0))
	root.add_child(toast_box)
	_toast_label = Label.new()
	GameTheme.set_font(_toast_label, 1)
	_toast_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_toast_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_toast_row = HBoxContainer.new()
	_toast_row.name = "Row"
	_toast_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_toast_row.alignment = BoxContainer.ALIGNMENT_CENTER
	toast_box.add_child(_toast_row)
	_toast_row.add_child(_toast_label)

## Roster news in the players' own colours: `parts` = [[text, Color or null], ...], one label per word group, the
## row's gap = one space. The plain label keeps the whole message (tests, held toasts) but hides while parts show.
func _set_toast_parts(parts: Array) -> void:
	for i in range(_toast_row.get_child_count() - 1, 0, -1):
		var ch := _toast_row.get_child(i)
		_toast_row.remove_child(ch)
		ch.queue_free()
	_toast_label.visible = parts.is_empty()
	if parts.is_empty():
		return
	var f := _toast_label.get_theme_font(&"font")
	var gap := f.get_string_size(" ", HORIZONTAL_ALIGNMENT_LEFT, -1, _toast_label.get_theme_font_size(&"font_size")).x if f != null else GameTheme.px(3)
	_toast_row.add_theme_constant_override(&"separation", int(gap))
	for p: Array in parts:
		var l := Label.new()
		GameTheme.set_font(l, 1)
		l.mouse_filter = Control.MOUSE_FILTER_IGNORE
		l.text = String(p[0])
		if p.size() > 1 and p[1] is Color:
			l.add_theme_color_override(&"font_color", p[1])
		_toast_row.add_child(l)

## Lane play-fix: "Autosaved" sat on the Home marker at the top edge. How far a toast at `pos` drops to sit under the
## waypoint markers it would cover (0 = none, or no clear room within a third of the screen). Never less than it
## already dropped for this toast, so a marker sliding along the edge as you walk cannot make the toast hop.
const MARK_GAP := 6             # art px: clears a marker's edge arrow too
var _toast_drop := 0.0
func _drop_under_marks(pos: Vector2, sz: Vector2, keep_off: Array, k: float) -> float:
	var par := get_parent()
	var wm = par.get("wp_markers") if par != null else null
	if wm == null or not is_instance_valid(wm):
		return 0.0
	var marks: Array = wm.mark_rects()
	var drop := _toast_drop
	for i in marks.size():          # each pass clears at least one marker, or stops
		var moved := false
		for r: Rect2 in marks:
			if Rect2(pos + Vector2(0, drop), sz).intersects(r.grow(MARK_GAP * k - 1.0)):
				drop = r.end.y + MARK_GAP * k - pos.y
				moved = true
		if not moved:
			break
	if drop > _view().y / 3.0 or _toast_spot([pos + Vector2(0, drop)], sz, keep_off, Vector2(-1, -1)).x < 0.0:
		return 0.0
	return drop

## ui-left 5: where a one-line toast in its usual spot under the resource bar ends, in screen px (the Diplomacy desk
## starts below it).
func toast_line_end() -> float:
	var k := float(GameTheme.ui_scale)
	var h := float(_toast_label.get_line_height())
	var sb := toast_box.get_theme_stylebox(&"panel")
	if sb != null:
		h += sb.get_minimum_size().y
	return maxf(_bars().x, 0.0) + 4.0 * k + ceilf(h)

## ui-left 5: the open desk's panel (group "toast_over"), or null. phone-hud: the full pages are in it too (each keeps
## the desk's strip for news, ui/news_room.gd); of two open ones the upper. Only pages in this HUD's own viewport:
## a group spans the whole tree, so a page of another game beside this one (tests) took the news.
func _desk_panel() -> Control:
	var best: Control = null
	if is_inside_tree():
		for n in get_tree().get_nodes_in_group(&"toast_over"):
			if n is Control and n.get_viewport() == get_viewport() and (n as Control).is_visible_in_tree() and (best == null or _layer_of(n) > _layer_of(best)):
				best = n
	return best

static func _layer_of(c: Control) -> int:
	var on := c.get_canvas_layer_node()
	return on.layer if on != null else 0

## nits-2: news on the desk covered its top line of words: while it stands there the desk keeps an empty strip `h` high
## for it (diplo_screen.gd _news_slot says where). No desk = the strip closes.
var _news_room: Control
func _desk_strip(desk: Control) -> Control:
	if desk == null:
		return null
	if is_instance_valid(_news_room) and desk.is_ancestor_of(_news_room):
		return _news_room
	return desk.find_child("NewsRoom", true, false) as Control      # looked for once per desk

## A14: the column the strip is in, down to where the strip ends: the top of what stands under it, else the column's end.
func _desk_place(desk: Control) -> Rect2:
	var strip := _desk_strip(desk)
	var col := strip.get_parent() as BoxContainer if strip != null else null
	if col == null:
		return desk.get_global_rect()
	var r := col.get_global_rect()
	for i in range(strip.get_index() + 1, col.get_child_count()):
		var c := col.get_child(i) as Control
		if c != null and c.visible:
			r.end.y = c.get_global_rect().position.y - col.get_theme_constant(&"separation")
			break
	return _in_sight(r)

## small-9: a full stock makes the Build page wider than the smallest phone: the part of the column that is on the screen.
func _in_sight(r: Rect2) -> Rect2:
	var g := 2.0 * GameTheme.ui_scale
	var from := maxf(r.position.x, g)
	var to := minf(r.end.x, _view().x - g)
	return Rect2(from, r.position.y, to - from, r.size.y) if to > from else r

## The news fitted to that column, and where it stands: on the end of the strip.
func _stand_on(desk: Control, view: Vector2, k: float) -> Vector2:
	var at := _desk_place(desk)
	_fit_toast_width(minf(at.size.x, _toast_cap(view, k)), k)
	var sz := toast_box.get_combined_minimum_size()
	return Vector2(floorf(at.get_center().x - sz.x * 0.5), maxf(0.0, at.end.y - sz.y - (_card_h if _card_desk == desk else 0.0)))

## The strip holds the news, the army's card (small-6), or the card with the news over it.
var _toast_desk: Control
var _toast_h := 0.0
var _card_desk: Control
var _card_h := 0.0
func _desk_room(desk: Control, h: float) -> void:
	_toast_desk = desk
	_toast_h = h
	_open_strip()

func _open_strip() -> void:
	var up: bool = is_instance_valid(_card_desk)
	var desk: Control = _card_desk if up else (_toast_desk if is_instance_valid(_toast_desk) else null)
	var h := (_card_h if up else 0.0) + (_toast_h if is_instance_valid(_toast_desk) and _toast_desk == desk else 0.0)
	var strip := _desk_strip(desk)
	if _news_room != null and is_instance_valid(_news_room) and _news_room != strip:
		_news_room.visible = false
	_news_room = strip
	if strip != null:
		if strip.custom_minimum_size.y != h:
			strip.custom_minimum_size.y = h
			if strip.visible and strip.has_method(&"take"):      # phone-hud: longer news over the same open page
				strip.take()
		strip.visible = true

## ui-left 5: the desk is drawn above this HUD, so a toast standing on it moves to a layer above the desk while it is
## there, and back into the HUD after.
const TOAST_LIFT_LAYER := 13
var _toast_lift: CanvasLayer
var _toast_at := -1
func _lift_toast(on: bool) -> void:
	if on == (toast_box.get_parent() != root):
		return
	if on:
		_toast_at = toast_box.get_index()
		toast_box.reparent(_lifted(), false)
	else:
		toast_box.reparent(root, false)
		root.move_child(toast_box, mini(_toast_at, root.get_child_count() - 1))

func _lifted() -> Control:
	if _toast_lift == null:
		_toast_lift = CanvasLayer.new()
		_toast_lift.name = "ToastLift"
		_toast_lift.layer = TOAST_LIFT_LAYER
		var hold := Control.new()
		hold.name = "Hold"
		hold.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_toast_lift.add_child(hold)
		hold.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		add_child(_toast_lift)
	var on := _toast_lift.get_child(0) as Control
	on.theme = root.theme
	return on

func _place_toast() -> void:
	if toast_box == null or not toast_box.visible:
		return
	var k := GameTheme.ui_scale
	var view := _view()
	_fit_toast_width(_toast_cap(view, k), k)
	var sz := toast_box.get_combined_minimum_size()
	toast_box.set_anchors_preset(Control.PRESET_TOP_LEFT)
	var pos := Vector2(floorf((view.x - sz.x) * 0.5), maxf(_bars().x, 0.0) + 4 * k)
	# v0.1.5: a wide toast (two done alerts) reached left over the clock card's last line: drop it under the card.
	# lane charter2: nor over a right-docked panel (the building panel's title, the minimap): first slide left of
	# it, then under the card and left of it, else under everything. Runs on placement only (a few rect tests).
	var card := _clock_card_rect()
	var keep_off: Array = [card.grow(2 * k)] if card.has_area() else []
	# v0.2.1: nor over the resource bar itself (22 goods = a 4th chip row, taller than the clock card, so the "under
	# the card" spots landed on the bar's last row)
	var top: Rect2 = _colony_hud.top_rect() if _colony_hud != null else Rect2()
	if top.has_area():
		keep_off.append(top.grow(2 * k))
	var side: Array = _colony_hud.side_rects() if _colony_hud != null and _colony_hud.has_method("side_rects") else []
	var left_of := view.x
	var below := pos.y
	for r: Rect2 in side:
		keep_off.append(r.grow(2 * k))
		left_of = minf(left_of, r.position.x - 4 * k)
		below = maxf(below, r.end.y + 4 * k)
	if card.has_area():
		below = maxf(below, card.end.y + 4 * k)
	# qa-1210: nor over the Controls card (its x) or the STORAGE FULL banner ("Saved" sat on both at 1366x768).
	if _clock_hud != null and _clock_hud.has_method("banner_rect"):
		var bn: Rect2 = _clock_hud.banner_rect()
		if bn.has_area():
			keep_off.append(bn.grow(2 * k))
			below = maxf(below, bn.end.y + 4 * k)
		var hc: Rect2 = _clock_hud.help_rect()
		if hc.has_area():
			keep_off.append(hc.grow(2 * k))
	var army := army_banner_rect()        # nor over "X's army is here"
	if army.has_area():
		keep_off.append(army.grow(2 * k))
		below = maxf(below, army.end.y + 4 * k)
	# lane polish (10b): nor over the open right-click area menu ("Shelter finished" sat on it); no clear spot = the
	# toast waits hidden until the menu closes.
	# navy-n9: nor over the map's own panels (ARMY, NAVY, AIR, the waypoint list: the "banner_dodge" group); a stale
	# "Route blocked" sat on the ARMY panel's first row in navyqa's navy_05_unload_beach at 1280x720. A right-hand
	# panel also moves the slid spot left of it, as a right-docked side panel does.
	for br: Rect2 in map_panel_rects():
		keep_off.append(br.grow(2 * k))
		if br.get_center().x > view.x * 0.5:
			left_of = minf(left_of, br.position.x - 4 * k)
	var menu := _area_menu_rect()
	if menu.has_area():
		keep_off.append(menu.grow(2 * k))
	# lane polish-2: nor over the Command card ("Nothing to chop in that area" sat on its buttons at 2560x1440); with
	# no clear spot up top the toast drops under the card.
	var cmd_card := _command_card_rect()
	if cmd_card.has_area():
		keep_off.append(cmd_card.grow(2 * k))
		below = maxf(below, cmd_card.end.y + 4 * k)
	# look-fix 3: nor over the goal cards ("The town charter is signed..." hid the first steps' title and x) or the
	# Health and Pack bars (the wide "No free crew..." message).
	var goals := _goal_cards_rect()
	if goals.has_area():
		keep_off.append(goals.grow(2 * k))
	var low_bars: Rect2 = _colony_hud.bottom_rect() if _colony_hud != null else Rect2()
	if low_bars.has_area():
		keep_off.append(low_bars.grow(2 * k))
	var under_card := card.end.y + 4 * k if card.has_area() else pos.y
	var slid := maxf(4 * k, minf(pos.x, left_of - sz.x))
	var screens := open_screen_rects()
	toast_over = false
	var desk: Control = _desk_panel() if screens.is_empty() else null
	if desk != null and _toast_spot([pos, Vector2(slid, pos.y), Vector2(pos.x, under_card), Vector2(slid, under_card)],
			sz, keep_off, Vector2(-1, -1)).x < 0.0:
		# ui-left 5: no clear spot above the open Diplomacy desk: the toast stands on the desk, in the strip
		# it keeps for news and no wider than that, instead of half behind its top edge.
		# Short news that fits beside the desk, under the minimap and its Zoom line, goes there and covers nothing.
		var dr := desk.get_global_rect()
		var by := dr.position.y
		for r: Rect2 in side:
			by = maxf(by, r.end.y + 4 * k)
		if status_label.is_visible_in_tree() and status_label.text != "":   # the PAUSED / Zoom line under the minimap
			by = maxf(by, status_label.get_global_rect().end.y + 2 * k)
		# nits-1224: nor over the multiplayer row (Letters, the players chip) or the session chip in that column.
		var row: Array = [session_chip_rect()]
		for c in [players_chip, letters_button]:
			if c is Control and is_instance_valid(c) and (c as Control).is_visible_in_tree():
				row.append((c as Control).get_global_rect())
		for r: Rect2 in row:
			if r.has_area():
				keep_off.append(r.grow(2 * k))
				if r.end.x > dr.end.x:
					by = maxf(by, r.end.y + 2 * k)
		# Longer news may wrap to that same column, but never to a tall thin strip (nits-1224): then it keeps its usual
		# wide shape and stands in a free row round the desk (join-3: on the desk it hid the chosen civ's row), else on it.
		var room := view.x - dr.end.x - 4 * k
		if sz.x > room:
			_fit_toast_width(room, k)
			sz = toast_box.get_combined_minimum_size()
		pos = Vector2(floorf((dr.end.x + view.x - sz.x) * 0.5), by)
		if sz.x > room or sz.x < sz.y * TOAST_SHAPE or pos.y + sz.y > view.y - 4 * k \
				or _toast_spot([pos], sz, keep_off, Vector2(-1, -1)).x < 0.0:
			_fit_toast_width(minf(dr.size.x, _toast_cap(view, k)), k)
			sz = toast_box.get_combined_minimum_size()
			pos = _toast_below_screens([dr], sz, keep_off, view, k)
			if pos.x < 0.0:
				pos = _stand_on(desk, view, k)
				sz = toast_box.get_combined_minimum_size()
				toast_over = true
	elif screens.is_empty():
		var spots := [pos, Vector2(slid, pos.y), Vector2(pos.x, under_card), Vector2(slid, under_card)]
		var fb := Vector2(pos.x, below)
		var mp := map_panel_rects()
		var hit_mp := false
		for br: Rect2 in mp:
			hit_mp = hit_mp or Rect2(fb, sz).intersects(br.grow(2 * k))
		if hit_mp and _toast_spot(spots, sz, keep_off, Vector2(-1, -1)).x < 0.0:
			# navy-n9: the last-resort spot (under everything) would sit on a map panel (the wide "those are planes"
			# refusal crosses the ARMY / AIR panels at 1280x720 and 1920x1080): it wraps to the gap between the
			# left-hand and right-hand map panels and sits in it under the top cards (dropping it under the panels
			# put it on the hotbar).
			var gl := 4 * k
			var gr := view.x - 4 * k
			for br: Rect2 in mp:
				if br.get_center().x > view.x * 0.5:
					gr = minf(gr, br.position.x - 4 * k)
				else:
					gl = maxf(gl, br.end.x + 4 * k)
			if gr - gl >= 40 * k:
				if sz.x > gr - gl:
					_fit_toast_width(gr - gl + 8 * k, k)
					sz = toast_box.get_combined_minimum_size()
				fb = Vector2(floorf(gl + maxf(0.0, gr - gl - sz.x) * 0.5), below)
				spots = []
		pos = _toast_spot(spots, sz, keep_off, Vector2(-1, -1))
		if pos.x < 0.0 and not spots.is_empty():
			pos = _toast_lane(keep_off, sz, spots[0].y, view, k)
			sz = toast_box.get_combined_minimum_size()
		if pos.x < 0.0:
			pos = fb
		_toast_drop = _drop_under_marks(pos, sz, keep_off, k)
		pos.y += _toast_drop
	else:
		pos = _toast_below_screens(screens, sz, keep_off, view, k)
		if pos.x < 0.0:
			pos = _toast_by_bar(screens, keep_off, view, k)
			sz = toast_box.get_combined_minimum_size()
		if pos.x < 0.0:
			if not _toast_news.is_empty() and _space_open():
				toast_box.visible = false       # news nobody asked for: read once the space screen is closed
				_hold_toast()
				return
			# lane v021-govfix G11: no free spot round the window (the Government / Economy window at 1280x720): the
			# toast draws over the window's top edge (this layer is above the screens) instead of waiting hidden
			# until it closes, so a refused press is never a silent no-op on screen.
			# words-1222: a window with a free gap on its title row (Economy) takes it there, off its tabs.
			var gap := _toast_in_window(view, k)
			if gap.z < 0.0:
				toast_box.visible = false       # the window's own message is up: this one waits for it
				_hold_toast()
				return
			toast_over = true
			if gap.x >= 0.0:
				sz = toast_box.get_combined_minimum_size()
				pos = Vector2(gap.x, gap.y)
			else:
				# phone-hud: on a full page it covered the first line of words: it stands in the page's own strip for
				# news, as on the desk. A window without one, or with another window over that place: as before.
				desk = _desk_panel()
				if desk != null:
					pos = _stand_on(desk, view, k)
					sz = toast_box.get_combined_minimum_size()
					var own := desk.get_global_rect()
					if screens.any(func(r: Rect2) -> bool: return r != own and r.intersects(Rect2(pos, sz))):
						desk = null
						_fit_toast_width(_toast_cap(view, k), k)
				if desk == null:
					sz = toast_box.get_combined_minimum_size()
					pos = toast_over_screens(screens, sz, view, k, open_screen_heads(view))
	_lift_toast(desk != null and toast_over and _layer_of(desk) >= layer)
	_desk_room(desk if toast_over else null, sz.y)
	if menu.has_area() and Rect2(pos, sz).intersects(menu.grow(2 * k)):
		toast_box.visible = false
		_hold_toast()
		return
	toast_box.position = pos
	toast_box.size = sz

## words-1222: the toast's spot inside an open window that offers one (econ_screen toast_room / toast_spot), wrapped to
## it: (x, y, 0); x -1 = none; z -1 = the window's own message is up there.
func _toast_in_window(view: Vector2, k: float) -> Vector3:
	for c in _screen_nodes:
		if not is_instance_valid(c) or not c.has_method("toast_room"):
			continue
		var room: float = c.toast_room(view)
		if room < 40.0 * k:
			continue
		if c.toast_up():
			return Vector3(-1, -1, -1)
		_fit_toast_width(room + 8.0 * k, k)
		var p: Vector2 = c.toast_spot(view, toast_box.get_combined_minimum_size())
		if p.x >= 0.0:
			return Vector3(p.x, p.y, 0)
		_fit_toast_width(_toast_cap(view, k), k)
	return Vector3(-1, -1, 0)

## look-fix 3: the widest a message gets before it wraps (art px of text and bubble): one as wide as the window read as
## a bar across the game and hid whatever stood in that row. Never wider than the view.
const TOAST_MAX_ART := 320
const TOAST_SHAPE := 2.0        # nits-1224: a wrapped message is at least this many times wider than tall
static func _toast_cap(view: Vector2, k: float) -> float:
	return minf(view.x, (TOAST_MAX_ART + 8) * k)

## look-fix 3: no window open and the usual spots are taken: the highest line from `from_y` down with a free stretch,
## as near the middle as it goes; a stretch a little narrow for the text gets it on more lines. (-1, -1) = none, and the
## message keeps its usual width.
const TOAST_LANE_MIN := 130     # art px
func _toast_lane(keep_off: Array, sz: Vector2, from_y: float, view: Vector2, k: float) -> Vector2:
	var ys: Array = [from_y]
	for r: Rect2 in keep_off:
		if r.end.y > from_y:
			ys.append(ceilf(r.end.y))
	ys.sort()
	for y: float in ys:
		if y + sz.y > view.y - 4 * k:
			break
		var x: float = SurvivalHud.banner_free_x(keep_off, y, sz, view.x, 4.0 * k, 0.0)
		if x >= 0.0:
			return Vector2(floorf(x), y)
		var span: Vector2 = SurvivalHud.banner_widest(keep_off, y, sz.y, view.x, 4.0 * k, 0.0)
		if span.y - span.x < TOAST_LANE_MIN * k:
			continue
		_fit_toast_width(span.y - span.x + 8.0 * k, k)
		var s2 := toast_box.get_combined_minimum_size()
		x = SurvivalHud.banner_free_x(keep_off, y, s2, view.x, 4.0 * k, 0.0)
		if x >= 0.0 and y + s2.y <= view.y - 4 * k:
			return Vector2(floorf(x), y)
		_fit_toast_width(_toast_cap(view, k), k)
	return Vector2(-1, -1)

## look-fix 3: a window is open and the message finds no spot round it at its usual width: on more lines in the corner
## left of the menu bar, under the window. (-1, -1) = too narrow or too low there (a phone, a window to the bottom).
func _toast_by_bar(screens: Array, keep_off: Array, view: Vector2, k: float) -> Vector2:
	var bar: Rect2 = _colony_hud.menu_bar_rect() if _colony_hud != null and is_instance_valid(_colony_hud) else Rect2()
	if not bar.has_area():
		return Vector2(-1, -1)
	var low := 0.0
	for r: Rect2 in screens:
		low = maxf(low, r.end.y + 2 * k)
	var right := bar.position.x
	var cluster: Rect2 = _colony_hud.bottom_rect()
	if cluster.has_area():
		right = minf(right, cluster.position.x)
	right -= 4 * k
	if right - 4 * k < TOAST_LANE_MIN * k:
		return Vector2(-1, -1)
	_fit_toast_width(right + 4 * k, k)
	var sz := toast_box.get_combined_minimum_size()
	var p := Vector2(floorf((right + 4 * k - sz.x) * 0.5), floorf(minf(bar.get_center().y - sz.y * 0.5, view.y - 2 * k - sz.y)))
	if p.y >= low and p.x >= 0.0 and _toast_spot([p], sz, keep_off, Vector2(-1, -1)).x >= 0.0:
		return p
	_fit_toast_width(_toast_cap(view, k), k)
	return Vector2(-1, -1)

## Lane v021-govfix2 G11: a toast wider than the screen (the charter's refusal at 1280x720 was 1372 px on a 1280 px
## view and ran off the right edge) wraps onto more lines inside the view instead. Acts on change only.
func _fit_toast_width(view_w: float, k: float) -> void:
	var w := 0.0
	if _toast_label.visible and _toast_label.text != "":
		var font := _toast_label.get_theme_font(&"font")
		var fs := _toast_label.get_theme_font_size(&"font_size")
		var natural := font.get_string_size(_toast_label.text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x if font != null else 0.0
		var pad := 0.0
		var sb := toast_box.get_theme_stylebox(&"panel")
		if sb != null:
			pad = sb.get_minimum_size().x
		w = toast_wrap_w(natural, pad, view_w, k)
	if _toast_label.custom_minimum_size.x != w:
		_toast_label.autowrap_mode = TextServer.AUTOWRAP_OFF if w <= 0.0 else TextServer.AUTOWRAP_WORD_SMART
		_toast_label.custom_minimum_size.x = w
		if w > 0.0:
			# navy-n9b: a Label shapes its wrapped lines at its CURRENT width, which the HBox only sets on the next
			# sort, so the box got the old (one-line) height and the 2nd line hung under it. Size it to the wrap
			# width now and re-ask its height.
			_toast_label.size = Vector2(w, _toast_label.size.y)
			_toast_label.update_minimum_size()
		else:
			# v032-join: back on one line after a narrower try: the box asks for the same size as before, so nothing
			# sorts the row again, and the label kept the narrow width with its words hanging out on the left.
			_toast_label.update_minimum_size()
			_toast_label.size = Vector2.ZERO        # = as big as its words

## The toast label's wrap width in screen px: 0 = one line (it fits: text + the bubble's padding within the view less
## a 4 art px margin each side), else the widest the text may be so the bubble fits on screen.
static func toast_wrap_w(natural_w: float, pad: float, view_w: float, k: float) -> float:
	var room := view_w - 8.0 * k - pad
	if natural_w <= room:
		return 0.0
	return floorf(maxf(room, 40.0 * k))

## Lane v021-govfix G11: the toast's spot when nothing round the open windows is free: centred, just inside the
## top edge of the highest window (on screen).
## v024-simp (item 14): `heads` = the open windows' title rows (screen rects): the toast stacks just under them, so
## "Autosaved" never covers the Economy header's date and currency name.
static func toast_over_screens(screens: Array, sz: Vector2, view: Vector2, k: float, heads: Array = []) -> Vector2:
	var high := view.y
	for r: Rect2 in screens:
		high = minf(high, r.position.y)
	var top := high + 4 * k
	for h: Rect2 in heads:
		if h.has_area():
			top = maxf(top, h.end.y + 2 * k)
	var y := clampf(top, 0.0, maxf(0.0, view.y - sz.y))
	return Vector2(maxf(0.0, floorf((view.x - sz.x) * 0.5)), y)

## Lane polish (10b): the right-click area menu's card (ui/area_menu.gd, owned by main's selection layer) while it is
## open, as a screen rect; else empty.
func _area_menu_rect() -> Rect2:
	var par := get_parent()
	var sel = par.get("selection") if par != null else null
	if sel == null or not is_instance_valid(sel):
		return Rect2()
	var m = sel.get("menu")
	if m == null or not is_instance_valid(m) or not m.has_method("is_open") or not m.is_open():
		return Rect2()
	return (m.card as Control).get_global_rect()

## Lane polish-2: the Command card (game/command_mode.gd, main.command) while it is on screen, as a screen rect; else
## empty.
func _command_card_rect() -> Rect2:
	var par := get_parent()
	var cm = par.get("command") if par != null else null
	if cm == null or not is_instance_valid(cm):
		return Rect2()
	var c = cm.get("card")
	if c == null or not is_instance_valid(c) or not (c is Control) or not (c as Control).is_visible_in_tree():
		return Rect2()
	return cm.tools_rect() if cm.has_method("tools_rect") else (c as Control).get_global_rect()   # own-levers: with the zone row

## lane cit-ui2: a full-screen window (Government, People, Economy, Trade, Tech, Build, Storage, Overview...) is open:
## the toast never covers it (it sat on Government's tab row). ONE rule for all of them: the toast goes into the
## strip under the window, centred between the window and the menu bar when it fits there, else beside the bar
## (left, then right), else above the window. No free spot (a window filling the screen) = Vector2(-1, -1): the toast
## waits hidden and shows for TOAST_WAIT_MS once the window closes.
func _toast_below_screens(screens: Array, sz: Vector2, keep_off: Array, view: Vector2, k: float) -> Vector2:
	var keep: Array = keep_off.duplicate()
	var low := 0.0
	var high := view.y
	for r: Rect2 in screens:
		keep.append(r.grow(2 * k))
		low = maxf(low, r.end.y)
		high = minf(high, r.position.y)
	var bar := Rect2()
	if _colony_hud != null and is_instance_valid(_colony_hud):
		bar = _colony_hud.menu_bar_rect()
		for r: Rect2 in [_colony_hud.bottom_rect(), _colony_hud.top_rect()]:
			if r.has_area():
				keep.append(r.grow(2 * k))
	var floor_y := view.y
	if bar.has_area():
		keep.append(bar.grow(2 * k))
		floor_y = bar.position.y
	var cx := floorf((view.x - sz.x) * 0.5)
	var spots: Array = [Vector2(cx, floorf(low + (floor_y - low - sz.y) * 0.5))]
	if bar.has_area():
		var by := floorf(bar.get_center().y - sz.y * 0.5)
		spots.append(_slide(Vector2(bar.position.x - 6 * k - sz.x, by), sz, keep, -1.0, 6 * k))
		spots.append(_slide(Vector2(bar.end.x + 6 * k, by), sz, keep, 1.0, 6 * k))
	spots.append(Vector2(cx, high - 4 * k - sz.y))
	var fits: Array = []
	for p: Vector2 in spots:
		if p.x >= 0.0 and p.y >= 0.0 and p.x + sz.x <= view.x and p.y + sz.y <= view.y:
			fits.append(p)
	return _toast_spot(fits, sz, keep, Vector2(-1, -1))

## Slide a `sz` toast at `p` sideways (dir -1 = left, 1 = right) past whatever of `keep` it hits (the health/pack
## row, the recent strip beside the bar...), a few hops at most; the caller drops it if it ends off screen.
static func _slide(p: Vector2, sz: Vector2, keep: Array, dir: float, gap: float) -> Vector2:
	for hop in 4:
		var hit := false
		for o: Rect2 in keep:
			if Rect2(p, sz).intersects(o):
				p.x = (o.position.x - gap - sz.x) if dir < 0.0 else (o.end.x + gap)
				hit = true
				break
		if not hit:
			break
	return p

## Screen rects of the panels of the full-screen windows open now: any sibling (main's child, like this HUD) with a
## visible click-stopping `root` Control and a visible `panel` Control (the colony HUD's root lets clicks through).
func open_screen_rects() -> Array:
	var out: Array = []
	var par := get_parent()
	if par == null:
		return out
	if par.get_child_count() != _screen_scan:
		_screen_scan = par.get_child_count()
		_screen_nodes.clear()
		for c in par.get_children():
			if c != self and c.get("root") is Control and c.get("panel") is Control:
				_screen_nodes.append(c)
		_screen_nodes.append_array(more_screens)
	for c in _screen_nodes:
		if not is_instance_valid(c):
			_screen_scan = -1                # a freed window (world swap): rescan next time
			continue
		var r: Control = c.get("root")
		var p: Control = c.get("panel")
		if r != null and p != null and r.mouse_filter == Control.MOUSE_FILTER_STOP and r.is_visible_in_tree() \
				and p.is_visible_in_tree():
			out.append(p.get_global_rect())
	return out

func _space_open() -> bool:
	return more_screens.any(func(c): return is_instance_valid(c) and c.root.is_visible_in_tree())

## small-9: the open windows themselves, for the alarm card: those of open_screen_rects, the Diplomacy desk, and the
## letters' windows, the players' list and the space pages, which are not children of main.
var _win_nodes: Array = []
var _win_scan := -1
func open_windows() -> Array:
	var par := get_parent()
	if par == null:
		return []
	var let = par.get("letters_ui")
	var n: int = par.get_child_count() + (1000 * let.get_child_count() if let is Node else 0) + (100000 if is_instance_valid(players_panel) else 0) \
			+ 1000000 * alarm_screens.size()
	if n != _win_scan or _win_nodes.any(func(c): return not is_instance_valid(c)):
		_win_scan = n
		_win_nodes = par.get_children() + (let.get_children() if let is Node else []) + alarm_screens.filter(func(c): return is_instance_valid(c))
		if is_instance_valid(players_panel) and not _win_nodes.has(players_panel):
			_win_nodes.append(players_panel)
		_win_nodes = _win_nodes.filter(func(c): return c != self and c.get("root") is Control and c.get("panel") is Control)
	return _win_nodes.filter(func(c): return c.panel.is_visible_in_tree() \
			and (c.root.mouse_filter == Control.MOUSE_FILTER_STOP or c.panel.is_in_group(&"toast_over")))

## Shut them all, the upper ones first.
func shut_windows() -> void:
	var on := open_windows()
	on.sort_custom(func(a, b): return _layer_of(a.panel) > _layer_of(b.panel))
	for c in on:
		if c.has_method("close"):
			c.close()

## v024-simp (item 14): the title rows of the open windows (screen rects): a window's `open_header_rect(view)` when
## it has one (the Economy window: its rects lag a frame on open), else a visible "Header" row inside its panel, else
## the first row of its panel. look-fix 3: and its row of tabs, so a message over the window leaves both free.
func open_screen_heads(view: Vector2) -> Array:
	var out: Array = []
	for c in _screen_nodes:
		if not is_instance_valid(c):
			continue
		var r: Control = c.get("root")
		var p: Control = c.get("panel")
		if r == null or p == null or r.mouse_filter != Control.MOUSE_FILTER_STOP or not r.is_visible_in_tree() \
				or not p.is_visible_in_tree():
			continue
		if c.has_method("open_header_rect"):
			out.append(c.open_header_rect(view))
		else:
			var h := p.find_child("Header", true, false) as Control
			if h == null:
				h = _first_row(p)
			if h != null and h.is_visible_in_tree():
				out.append(h.get_global_rect())
		for tb in [c.get(&"tabs"), c.get(&"tabs_grid"), p.find_child("Tabs", true, false) if c.get(&"tabs") == null else null]:
			if tb is Control and (tb as Control).is_visible_in_tree():
				out.append((tb as Control).get_global_rect())
	return out

## The title row of a window that did not name it: the first row (an HBox or its title) of its panel's column, else null.
static func _first_row(p: Control) -> Control:
	var n: Node = p
	for i in 3:
		if n.get_child_count() == 0:
			return null
		n = n.get_child(0)
		if n is HBoxContainer or n is Label:
			return n as Control
	return null

## The first of `spots` where a `sz` toast covers none of `keep_off`, else `fallback`.
static func _toast_spot(spots: Array, sz: Vector2, keep_off: Array, fallback: Vector2) -> Vector2:
	for p: Vector2 in spots:
		var r := Rect2(p, sz)
		var clear := true
		for o: Rect2 in keep_off:
			if r.intersects(o):
				clear = false
				break
		if clear:
			return p
	return fallback

## The goal cards' column (ui/goal_cards.gd, a sibling), empty while it is not shown.
func _goal_cards_rect() -> Rect2:
	var gc = get_parent().get_node_or_null(^"GoalCards") if get_parent() != null else null
	return gc.placed if gc != null else Rect2()

## The survival HUD's clock card (a sibling with card_rect()), empty if none / hidden.
func _clock_card_rect() -> Rect2:
	if _clock_hud == null or not is_instance_valid(_clock_hud):
		_clock_hud = null
		var par := get_parent()
		if par != null:
			for c in par.get_children():
				if c != self and c.has_method("card_rect"):
					_clock_hud = c
					break
	return _clock_hud.card_rect() if _clock_hud != null else Rect2()

## A message that must be read now: the answer to a press, "Saved". It takes the place of the one on screen; a news()
## message it cuts short comes back after it.
func toast(msg: String, parts: Array = [], ms := 2500) -> void:
	var now := Time.get_ticks_msec()
	if not _toast_news.is_empty() and _toast_news[0] == _toast and _toast != msg and now < _toast_until \
			and now - _toast_from < _say_slot():
		_say.push_front(_toast_news)
	_toast_news = []
	_unsay(msg)
	_show_toast(msg, parts, ms)

## lane news-said: a message nobody asked for (the world's news, done alerts, letters): shown at once when nothing is
## up, else it waits its turn. The same words twice are one message. `important` ones are not dropped in a crowd.
func news(msg: String, parts: Array = [], ms := 2500, important := false) -> void:
	var now := Time.get_ticks_msec()
	if msg == "":
		return
	if _toast == msg and now < _toast_until:
		_toast_until = maxi(_toast_until, now + ms)
		return
	for w: Array in _say:
		if w[0] == msg:
			w[3] = w[3] or important
			return
	_say.append([msg, parts, ms, important, now])
	if now >= _toast_until and _say.size() == 1 and not _news_off():
		_next_news()
		return
	while _say.size() > SAY_MAX:
		var i := 0
		while i < _say.size() and _say[i][3]:
			i += 1
		if i == _say.size():
			if i <= SAY_CAP:
				break
			i = 0
		_say.remove_at(i)

## Messages still waiting (tests, tools).
func news_waiting() -> Array:
	return _say.map(func(w): return w[0])

## Another world is on screen: what the last one still had to say is over.
func clear_news() -> void:
	_say.clear()
	_toast_news = []
	_cards.clear()
	if not _card.is_empty():
		_end_card()

## Take back waiting messages that begin with `head`, but not `cur` (navy_panel.drop_stale: a refusal that is out of date).
func drop_waiting(head: String, cur := "") -> void:
	_say = _say.filter(func(w): return w[0] == cur or not String(w[0]).begins_with(head))

func _unsay(msg: String) -> void:
	if not _say.is_empty():
		_say = _say.filter(func(w): return w[0] != msg)

## How long the message on screen stays while others wait: the newest of them is up SAY_LATE_MS after it came.
func _say_slot() -> int:
	if _say.is_empty():
		return SAY_MS
	return clampi((int(_say[-1][4]) + SAY_LATE_MS - _toast_from) / _say.size(), SAY_LOW_MS, SAY_MS)

## Ships in orbit fill the screen, or the window where to land is open: the town's news waits until I am back (what
## happens up there is said on that screen). True = not now. An answer to a press never waits.
var news_off := Callable()
func _news_off() -> bool:
	return news_off.is_valid() and news_off.call()

func _next_news() -> void:
	_toast_news = _say.pop_front()
	# Beside an open window the gap is narrow, and only a plain toast wraps to it.
	_show_toast(_toast_news[0], _toast_news[1] if open_screen_rects().is_empty() else [], _toast_news[2])

## A window hides the toast: its time starts when it can be read.
func _hold_toast() -> void:
	_toast_from = Time.get_ticks_msec()
	_toast_until = maxi(_toast_until, _toast_from + TOAST_WAIT_MS)

func _show_toast(msg: String, parts: Array, ms: int) -> void:
	_toast = msg
	_toast_from = Time.get_ticks_msec()
	_toast_until = _toast_from + ms
	_toast_label.text = msg
	_toast_drop = 0.0
	_set_toast_parts(parts)
	toast_box.visible = not _status_off.has("f1")
	_place_toast()

## navy-n9: the toast on screen now ("" none or timed out): an armed order panel drops a stale refusal by it.
func toast_text() -> String:
	return _toast if Time.get_ticks_msec() < _toast_until else ""

## navy-n9: the map's panels the toast keeps off (visible "banner_dodge" Controls), screen rects.
func map_panel_rects() -> Array:
	var out: Array = []
	if not is_inside_tree():
		return out
	for n in get_tree().get_nodes_in_group(&"banner_dodge"):
		if n is Control and (n as Control).is_visible_in_tree():
			var r := (n as Control).get_global_rect()
			if r.has_area():
				out.append(r)
	return out

## v0.2.3 polish: hide the toast now if it still says msg (a refusal the world has since moved past).
func drop_toast(msg: String) -> void:
	_unsay(msg)
	if _toast == msg and Time.get_ticks_msec() < _toast_until:
		_toast_until = 0
		toast_box.visible = false

func set_status(speed_text: String) -> void:
	_watch_session()
	status_label.text = speed_text
	if _news_off():
		if not _toast_news.is_empty() and _toast_news[0] == _toast and Time.get_ticks_msec() < _toast_until:
			_say.push_front(_toast_news)     # it was up when the screen opened
			_toast_news = []
			_toast_until = 0
	elif not _say.is_empty() and (Time.get_ticks_msec() >= _toast_until or Time.get_ticks_msec() - _toast_from >= _say_slot()):
		_next_news()
	var on := Time.get_ticks_msec() < _toast_until and not _status_off.has("f1")
	if toast_box.visible != on:
		toast_box.visible = on
	if on:
		_place_toast()                  # follows the resource bar (it grows a row as goods appear)
	if _notice_until > 0 or not _cards.is_empty():
		_tick_notice()

# --- Notice card (qa-1210) -------------------------------------------------------------------------------------------

## Show a short card: `title` (amber), an optional wrapped `line`, an optional colour swatch (a.a > 0) before the title.
func notice(title: String, line: String = "", col: Color = Color(0, 0, 0, 0), ms: int = NOTICE_MS) -> void:
	if not _card.is_empty() and _notice_until > 0 and Time.get_ticks_msec() - _notice_from < CARD_MIN_MS:
		_cards.push_front(_card)            # it comes back after this one
	_card = {}
	_show_notice(title, line, col, ms)

## lane news-said: a card that must be seen. It waits until the one on screen could be read (CARD_MIN_MS), then has its
## own time. `line` is the text, or a Callable that gives it as it is now ("" = no longer true: the card goes).
## `button` (with `act`) opens the place it is about and closes the card.
func card(title: String, line, button := "", act := Callable(), ms: int = NOTICE_MS) -> void:
	for c: Dictionary in _cards + [_card]:
		if c.get("title", "") == title:
			return
	_cards.append({"title": title, "line": line, "button": button, "act": act, "ms": ms})
	_next_card()

## Titles of the cards still waiting (tests, tools).
func cards_waiting() -> Array:
	return _cards.map(func(c): return c.title)

func _next_card() -> void:
	var now := Time.get_ticks_msec()
	if _notice_until > 0 and now < _notice_until and now - _notice_from < CARD_MIN_MS:
		return
	while not _cards.is_empty():
		var c: Dictionary = _cards.pop_front()
		var line := _card_line(c)
		if line != "" or not c.line is Callable:      # a plain card without a line (a stage) is its title
			_card = c
			_show_notice(c.title, line, Color(0, 0, 0, 0), c.ms)
			return

static func _card_line(c: Dictionary) -> String:
	return String(c.line.call()) if c.line is Callable else String(c.line)

## The card on screen says what is true now (game/alerts.gd poll, and when it comes back from under a window).
func refresh_card() -> void:
	if _card.is_empty() or _notice_until == 0:
		return
	var line := _card_line(_card)
	if line == "" and _card.line is Callable:
		_end_card()
	elif line != _notice_raw:
		_notice_raw = line
		notice_text = "%s: %s" % [_card.title, line]
		_notice_line.text = SurvivalHud._wrap(_notice_line, line, GameTheme.px(230))

## Take a card back whose words are no longer true.
func drop_notice(title: String) -> void:
	if _notice_until > 0 and _notice_title.text == title:
		_end_card()

func _end_card() -> void:
	_card = {}
	_notice_until = 0
	notice_box.visible = false

func _press_card() -> void:
	var act: Callable = _card.get("act", Callable())
	_end_card()
	if act.is_valid():
		act.call()

func _show_notice(title: String, line: String, col: Color, ms: int) -> void:
	you_card = false
	if notice_box == null:
		_build_notice()
	notice_text = title if line == "" else "%s: %s" % [title, line]
	for ch in _notice_head.get_children():
		if ch != _notice_title:
			_notice_head.remove_child(ch)
			ch.queue_free()
	if col.a > 0.0:
		var sw := PlayersPanel.swatch(col)
		_notice_head.add_child(sw)
		_notice_head.move_child(sw, 0)
	_notice_title.text = title
	_notice_raw = line
	_notice_line.text = SurvivalHud._wrap(_notice_line, line, GameTheme.px(230))
	_notice_line.visible = line != ""
	_notice_btn.text = String(_card.get("button", ""))
	_notice_btn.visible = _notice_btn.text != ""
	_notice_from = Time.get_ticks_msec()
	_notice_until = _notice_from + ms
	_squeezed = false
	notice_box.visible = false
	_tick_notice()

func _build_notice() -> void:
	notice_box = PanelContainer.new()
	notice_box.name = "Notice"
	notice_box.theme_type_variation = &"GameTooltip"
	notice_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	notice_box.visible = false
	root.add_child(notice_box)
	var col := VBoxContainer.new()
	col.mouse_filter = Control.MOUSE_FILTER_IGNORE
	col.add_theme_constant_override(&"separation", int(GameTheme.px(2)))
	notice_box.add_child(col)
	_notice_head = HBoxContainer.new()
	_notice_head.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_notice_head.alignment = BoxContainer.ALIGNMENT_CENTER
	_notice_head.add_theme_constant_override(&"separation", int(GameTheme.px(4)))
	col.add_child(_notice_head)
	_notice_title = Label.new()
	GameTheme.set_font(_notice_title, 1)
	_notice_title.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_notice_title.add_theme_color_override(&"font_color", NOTICE_TITLE_COL)
	_notice_head.add_child(_notice_title)
	_notice_line = Label.new()
	GameTheme.set_font(_notice_line, 1)
	_notice_line.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_notice_line.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	col.add_child(_notice_line)
	_notice_btn = Button.new()                # the army card's Show button (ui/army_banner.gd), same look
	_notice_btn.name = "Go"
	_notice_btn.theme_type_variation = &"GameButton"
	_notice_btn.focus_mode = Control.FOCUS_NONE
	_notice_btn.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	GameTheme.set_font(_notice_btn, 1)
	GameTheme.set_min(_notice_btn, Vector2(36, 16))
	_notice_btn.pressed.connect(_press_card)
	col.add_child(_notice_btn)

## Per frame while a notice is live (from set_status): hidden (and its time held) while F1 / a screen hides the badge,
## a full-screen window is open or the held players list (hold Tab; backtick too) is up, else placed. Off once its time is up.
func _tick_notice() -> void:
	var now := Time.get_ticks_msec()
	if now >= _notice_until:
		_notice_until = 0
		_card = {}
		if notice_box != null:
			notice_box.visible = false
	if not _cards.is_empty():
		_next_card()
	if _notice_until == 0:
		return
	# v021-fixup: the pause menu (and its Options) too: the "You are ..." card drew over it; it waits under it now.
	var hold: bool = not _status_off.is_empty() or not open_screen_rects().is_empty() \
		or (tab_list != null and tab_list.shown) or menu_open()
	# lane news-said: a card that waits its turn also waits for the open Diplomacy desk, which open_screen_rects does not
	# count (clicks pass beside it). A fire or a robber alarm (notice) still finds a free spot beside the desk.
	hold = hold or (not _card.is_empty() and _desk_panel() != null)
	if hold:
		_hold_notice(now)
	elif not _card.is_empty() and not notice_box.visible:
		refresh_card()                        # it waited: say what is true now
		if _notice_until == 0:
			return
	if notice_box.visible == hold:
		notice_box.visible = not hold
	if not hold:
		_place_notice()
		if not notice_box.visible:
			_squeezed = true                  # no room: the goal chooser gives way to its small button (notice_squeezed)
		if not _card.is_empty() and not notice_box.visible:
			_hold_notice(now)                 # no room for it yet

## ss1: the notice on screen found no room (320x568 with the goal chooser and the map open: the ship hint never came
## up). Read by ui/goal_cards.gd, whose chooser then shows the small "Goals" button until this notice is over.
var _squeezed := false
func notice_squeezed() -> bool:
	return _squeezed and _notice_until > 0

func _hold_notice(now: int) -> void:
	_notice_from = now
	_notice_until = maxi(_notice_until, now + TOAST_WAIT_MS * 2)

## The red line under the top bar came up, moved or went after the card and the badges were placed: they go round it at once.
func notice_off_banner() -> void:
	place_chips(_chip_moved)
	if notice_box != null and notice_box.visible:
		_place_notice()

## Centred under the resource bar, then pushed down past anything it would cover: the toast, the clock card, the
## Controls card, the STORAGE FULL banner, a right-docked panel. A few rect tests, only while the card is up.
func _place_notice(box: Control = notice_box) -> void:
	var k := GameTheme.ui_scale
	var view := _view()
	var sz := box.get_combined_minimum_size()
	var bars := _bars()
	var keep := map_panel_rects()
	for r: Rect2 in [_command_card_rect(), _goal_cards_rect(), _area_menu_rect()]:
		if r.has_area():
			keep.append(r)
	if box == notice_box:                 # the army's card and the alarm from orbit stand first: the notice goes round them
		if is_instance_valid(orbit_card) and orbit_card.is_visible_in_tree():
			keep.append(orbit_card.get_global_rect())
		if toast_box.visible:
			keep.append(Rect2(toast_box.position, toast_box.size))
		if army_banner_rect().has_area():
			keep.append(army_banner_rect())
		if status_label.is_visible_in_tree() and status_label.text != "":   # a phone: the card in the middle reaches the corner
			keep.append(status_label.get_global_rect())
		for c in [players_chip, letters_button]:
			if c is Control and c.is_visible_in_tree():
				keep.append(c.get_global_rect())
	var card := _clock_card_rect()
	if card.has_area():
		keep.append(card)
	if _clock_hud != null and _clock_hud.has_method("banner_rect"):
		for r: Rect2 in [_clock_hud.banner_rect(), _clock_hud.help_rect(), _clock_hud.build_dock_rect()]:
			if r.has_area():
				keep.append(r)
	if _colony_hud != null and _colony_hud.has_method("side_rects"):
		keep.append_array(_colony_hud.side_rects())
	var pos := _notice_spot(sz, keep, bars, view, k)
	if pos.y < 0.0:
		if box == notice_box:
			_notice_between(keep, bars, view)
			return
		pos.y = maxf(bars.x, 0.0) + 4 * k      # an alarm is never dropped for want of room: it lies over the cards
	box.position = pos
	box.size = sz

## The highest free place for a card of size `sz` in the middle, under the top bar and off every rect of `keep`; y -1 = none.
func _notice_spot(sz: Vector2, keep: Array, bars: Vector3, view: Vector2, k: float) -> Vector2:
	var pos := Vector2(floorf((view.x - sz.x) * 0.5), maxf(bars.x, 0.0) + 4 * k)
	for _i in keep.size():
		var moved := false
		for r: Rect2 in keep:
			if Rect2(pos, sz).intersects(r.grow(2 * k)):
				pos.y = r.end.y + 4 * k
				moved = true
		if not moved:
			break
	if pos.y + sz.y > minf(bars.y, bars.z if bars.z >= 0.0 else view.y) - 2 * k:
		pos.y = -1.0
	return pos

## Lane first-hour: no room under the cards (1024x768 with three goal cards and the map open: the fire and robbery cards
## never came up). The card stands between them instead, its line wrapped to the gap; hidden only if that fails too.
func _notice_between(keep: Array, bars: Vector3, view: Vector2) -> void:
	var g := 2.0 * GameTheme.ui_scale
	var x0 := g
	var x1 := view.x - g
	for r: Rect2 in keep:
		if r.end.x <= view.x * 0.5:
			x0 = maxf(x0, r.end.x + g + 1.0)
		elif r.position.x >= view.x * 0.5:
			x1 = minf(x1, r.position.x - g - 1.0)
	var sz := notice_box.get_combined_minimum_size()
	if sz.x > x1 - x0 and _notice_raw != "":
		_notice_line.text = SurvivalHud._wrap(_notice_line, _notice_raw, x1 - x0 - (sz.x - _notice_line.get_combined_minimum_size().x))
		sz = notice_box.get_combined_minimum_size()
	var pos := Vector2(floorf((x0 + x1 - sz.x) * 0.5), maxf(bars.x, 0.0) + 2.0 * g)
	for _i in keep.size():
		for r: Rect2 in keep:
			if Rect2(pos, sz).intersects(r.grow(g)):
				pos.y = r.end.y + 2.0 * g
	notice_box.visible = sz.x <= x1 - x0 and pos.y + sz.y <= minf(bars.y, bars.z if bars.z >= 0.0 else view.y) - g
	if notice_box.visible:
		notice_box.position = pos
		notice_box.size = sz

## Per frame while an enemy army stands at my town (ui/army_banner.gd): the card, hidden while the pause menu, the
## players list or F1 is up. small-9: an open page or window no longer hides it, he learns of the attack there too.
var army_banner: Control = null
var orbit_card: Control = null       # the alarm from orbit (ui/orbit_view.gd), once it was placed
## What takes the card away, of the reasons that take the badge away (status_off): F1, the landing laws and the "While you
## were away" card. The others are the open pages, one reason each, and there the card stays.
const CARD_OFF := ["f1", "landing", "away"]
var _card_off := false                    # its own place is under an open window (or the desk)
func place_banner(box: Control) -> void:
	if box != army_banner:
		orbit_card = box
	box.visible = not CARD_OFF.any(func(why): return _status_off.has(why)) and not (tab_list != null and tab_list.shown) \
		and not menu_open()
	if not box.has_method("fit"):        # SPACE: the alarm from orbit can't stand over a page: that place holds one card, the army's. It waits
		box.visible = box.visible and _status_off.is_empty() and open_screen_rects().is_empty()
		if box.visible:
			_place_notice(box)
		return
	if not box.visible:
		stand_card(box, null, 0.0)
		return
	# small-6: on a phone the Diplomacy desk takes the place under the cards and lay over half of the card and its Show
	# button. The card then stands on the end of the desk's own strip for news, as a message does; so on every full page.
	# Looked at again when a window changes; the two widths would wrap its words anew in every frame otherwise.
	var desk := _desk_panel()
	var wins := open_windows().map(func(c): return c.panel.get_global_rect())
	var key := [wins, _view(), GameTheme.ui_scale]
	if wins.is_empty() or not _card_off or key != _card_key:
		box.fit(_banner_room())
		_place_notice(box)
		_card_off = wins.any(func(r: Rect2): return r.intersects(Rect2(box.position, box.size)))
		if not _card_off:
			stand_card(box, null, 0.0)
			return
	_card_key = key
	var k := GameTheme.ui_scale
	var at := _desk_place(desk) if desk != null and _desk_strip(desk) != null else Rect2()
	if not at.has_area() or wins.any(func(r: Rect2): return r != desk.get_global_rect() and r.intersects(at)):
		stand_card(box, null, 0.0, true)       # a window with no strip for news: a bar over it, on none of its buttons
		box.fit(_view().x)
		var bar := box.get_combined_minimum_size()
		box.position = _bar_spot(box, bar, key, float(k))
		box.size = bar
		return
	box.fit(at.size.x)
	var sz := box.get_combined_minimum_size()
	stand_card(box, desk, sz.y + 2 * k)
	box.position = Vector2(floorf(at.get_center().x - sz.x * 0.5), maxf(0.0, at.end.y - sz.y))
	box.size = sz

## The army's card on `desk`, with `h` px of its strip, or back among the cards (null). `up`: above every window.
var _card_key := []
var _card_at := -1
func stand_card(box: Control, desk: Control, h: float, up := false) -> void:
	up = up or desk != null
	if up != (_toast_lift != null and box.get_parent() == _toast_lift.get_child(0)):
		if up:
			_card_at = box.get_index()
			box.reparent(_lifted(), false)
		else:
			box.reparent(root, false)
			root.move_child(box, mini(_card_at, root.get_child_count() - 1))
	if desk != _card_desk or h != _card_h:
		_card_desk = desk
		_card_h = h
		_open_strip()

## small-9: the highest place for a bar of `sz` over the open windows that covers no button and no words; with no such
## place no button, and the fewest words. It stays where it is until something comes under it, or while Show is held.
const BAR_LOOK_MS := 500
var _bar_at := Vector2.ZERO
var _bar_key := []
var _bar_cost := 0
var _bar_ms := 0
func _bar_spot(box: Control, sz: Vector2, key: Array, k: float) -> Vector2:
	var now := Time.get_ticks_msec()
	var mine := [key, sz]
	var same := mine == _bar_key
	if same and now - _bar_ms < BAR_LOOK_MS or not _bar_key.is_empty() and EconUi.held(box):
		return _bar_at
	_bar_key = mine
	_bar_ms = now
	var low := 99
	for c in open_windows():
		low = mini(low, _layer_of(c.panel))
	var hold: Array = []
	var words: Array = []
	_under_bar(get_parent(), 0, low, Rect2(Vector2.ZERO, _view()), box, hold, words)
	if same and _bar_costs(Rect2(_bar_at, sz), hold, words, _bar_cost + 1) <= _bar_cost:
		return _bar_at
	_bar_cost = 1 << 30
	for x: float in [floorf((_view().x - sz.x) * 0.5), 2.0 * k, _view().x - sz.x - 2.0 * k]:
		var got := _bar_row(x, sz, 2.0 * k, _view().y - sz.y, hold, words)
		if int(got.y) < _bar_cost or int(got.y) == _bar_cost and got.x < _bar_at.y:
			_bar_cost = int(got.y)
			_bar_at = Vector2(x, got.x)
	return _bar_at

## The highest place in this column, as (y, cost). Going down, a bar gets free only where a button or a text ends, so those
## rows are all it can be; one walk over the sorted edges counts them (every row by itself took too long on a full page).
static func _bar_row(x: float, sz: Vector2, y0: float, y1: float, hold: Array, words: Array) -> Vector2:
	var tops := PackedVector2Array()        # (edge, cost)
	var ends := PackedVector2Array()
	for part: Array in [[hold, 1000.0], [words, 1.0]]:
		var cost: float = part[1]
		for o: Rect2 in part[0]:
			if o.position.x < x + sz.x and o.end.x > x and o.end.y > y0:
				tops.append(Vector2(o.position.y, cost))
				ends.append(Vector2(o.end.y, cost))
	tops.sort()
	ends.sort()
	var best := Vector2(y0, INF)
	var n := 0.0
	var i := 0
	var j := 0
	var y := y0
	while true:
		while i < tops.size() and tops[i].x < y + sz.y:
			n += tops[i].y
			i += 1
		while j < ends.size() and ends[j].x <= y:
			n -= ends[j].y
			j += 1
		if n < best.y:
			best = Vector2(y, n)
		if n <= 0.0 or j >= ends.size() or ceilf(ends[j].x) > y1:
			return best
		y = ceilf(ends[j].x)
	return best

## What a bar at `r` covers: 1 for each text, 1000 for each button. Stops counting at `most`.
static func _bar_costs(r: Rect2, hold: Array, words: Array, most: int) -> int:
	var n := 0
	for o: Rect2 in hold:
		if r.intersects(o):
			n += 1000
			if n >= most:
				return n
	for o: Rect2 in words:
		if r.intersects(o):
			n += 1
			if n >= most:
				return n
	return n

## The buttons, fields and texts shown on layers from `low` up (what lies lower is behind the window and takes no click).
## Not looked into: the world, what lies on a lower layer, a button's own parts, and lists scrolled out of sight.
static func _under_bar(n: Node, on: int, low: int, cut: Rect2, skip: Node, hold: Array, words: Array) -> void:
	for c in n.get_children():
		if c == skip or c is Window or c is Node2D or ((c is CanvasItem or c is CanvasLayer) and not c.visible):
			continue
		var lay: int = c.layer if c is CanvasLayer else on
		var see := cut
		if c is Control:
			if lay < low:
				continue
			see = cut.intersection(c.get_global_rect())
			if c is Container and not see.has_area():
				continue
			if c is BaseButton or c is LineEdit or c is TextEdit or c is Range and c.mouse_filter != Control.MOUSE_FILTER_IGNORE \
					or c.mouse_filter == Control.MOUSE_FILTER_STOP and c.gui_input.get_connections().size() > 0 and _is_press(c):
				if see.has_area():
					hold.append(see)
				continue
			if (c is Label or c is RichTextLabel) and c.text != "" and see.has_area():
				words.append(see)
			if not (c.clip_contents or c is ScrollContainer):
				see = cut
			elif not see.has_area():
				continue
		if c.get_child_count() > 0:
			_under_bar(c, lay, low, see, skip, hold, words)

## A part that takes the click itself: a bare one, or a tile made of parts (the Build page's). A list and a window's root
## take the mouse too, but have buttons of their own in them: those are looked at one by one.
static func _is_press(c: Control) -> bool:
	return c.get_child_count() == 0 or c is Container and not c is ScrollContainer

## How wide the army's card may be: the window, or the middle strip beside the goal cards when that has room for its
## words. "has landed 217 tiles away" on one line lay over the goal cards' close button at 1280x720.
func _banner_room() -> float:
	var w := _view().x
	var strip := w - 2.0 * _goal_cards_rect().end.x
	return strip if strip >= GameTheme.px(BANNER_ART) and strip < w else w

const BANNER_ART := 200
func army_banner_rect() -> Rect2:
	return army_banner.get_global_rect() if army_banner != null and army_banner.is_visible_in_tree() else Rect2()

## "You are <name>, <colour>": once per session, on hosting or joining a shared world (my own roster row).
func _show_you_are(list: Array) -> void:
	if _sess_id == 0 or _you_shown == _sess_id:
		return
	for p in list:
		if bool(p.get("me", false)):
			_you_shown = _sess_id
			var ci := posmod(int(p.get("color", 0)), COLOR_WORDS.size())
			notice("You are %s, %s" % [PlayersPanel.name_of(p), COLOR_WORDS[ci]],
				"Your colour is your colony flag, your name tag and your marks on the map.", PlayersPanel.color_of(p))
			you_card = true
			return

## simp-a 7: the "You are <name>, <colour>" card is live (on screen, or waiting under a screen to show): the goal
## column (ui/goal_cards.gd) stays hidden till it is gone, so the two never cover the left side together.
var you_card := false
func colour_card_up() -> bool:
	return you_card and _notice_until > 0

# --- Multiplayer: players chip, Players panel and roster toasts (lane mp-ui-s4) ------------------------------------

## Tests and tools: follow this (duck-typed) session instead of the live one; null = back to the live lookup.
func bind_session(s) -> void:
	_sess_forced = s != null
	_follow(s)

## The session the HUD follows: bind_session()'s, else the live one (Contract's, else main's `net`).
func _live_session():
	if _sess_forced:
		return _sess if is_instance_valid(_sess) else null
	return PlayersPanel.live_session(self)

## Per frame (from set_status): an id compare only; the chip redraws on roster_changed (plus a 1 s signature
## backstop for a session that never emits it, e.g. a client), never every frame.
func _watch_session() -> void:
	var s = _live_session()
	var id: int = s.get_instance_id() if s != null else 0
	if id != _sess_id:
		_follow(s)
	elif s != null and Time.get_ticks_msec() >= _roster_poll_at:
		_roster_poll_at = Time.get_ticks_msec() + ROSTER_POLL_MS
		if roster_sig(s.players_info()) != _seen_sig:
			_on_roster()
			if players_panel != null and players_panel.session == s:
				players_panel._on_roster()

func _follow(s) -> void:
	if is_instance_valid(_sess) and _sess.has_signal("roster_changed") and _sess.roster_changed.is_connected(_on_roster):
		_sess.roster_changed.disconnect(_on_roster)
	_sess = s
	_sess_id = s.get_instance_id() if s != null else 0
	_seen.clear()
	PlayersPanel.removed_pids.clear()
	if s != null and s.has_signal("roster_changed"):
		s.roster_changed.connect(_on_roster)
	if tab_list != null:
		tab_list.follow(s)
	if players_panel != null and is_instance_valid(players_panel):
		players_panel.bind(s)
		if s == null:
			players_panel.close()
	_refresh_chip(false)
	if status_label != null:
		_layout()                                # the session's status line under the resource bar (or none)

func _on_roster() -> void:
	_refresh_chip(true)

func _roster() -> Array:
	return _sess.players_info() if is_instance_valid(_sess) else []

## Redraw the chip from the roster; with `news` also toast who joined / left / was removed since the last one.
func _refresh_chip(news: bool) -> void:
	var list := _roster()
	# lane mp-quit-polish-hud: the first roster after following a session (a guest's, when the HUD follows before the
	# welcome) is who is already here, not news: it toasted "Owen joined, Mia joined, ..." over "Joined <planet>".
	if news and not _seen.is_empty():
		var ev := roster_events(_seen, list, PlayersPanel.removed_pids)
		if not ev.is_empty():
			toast(_news_text(ev), roster_news_parts(ev))
	_show_you_are(list)
	for p in list:
		if bool(p.get("online", false)):
			PlayersPanel.removed_pids.erase(int(p.get("pid", -1)))
	_seen = roster_snapshot(list)
	_seen_sig = roster_sig(list)
	players_chip.show_roster(list)
	players_chip.set_meta("has_roster", not list.is_empty())
	_chip_visible()

func _chip_visible() -> void:
	if players_chip == null:
		return
	var on: bool = is_instance_valid(_sess) and bool(players_chip.get_meta("has_roster", false)) and _status_off.is_empty()
	if players_chip.visible != on:
		players_chip.visible = on
	if letters_button != null and letters_button.visible != on:
		letters_button.visible = on
	if on:
		_place_chip()

## Top right, right under the speed badge (its line kept even when it is empty, so the chip never jumps).
func _place_chip() -> void:
	if players_chip == null or not players_chip.visible:
		return
	var k := GameTheme.ui_scale
	var sz: Vector2 = players_chip.get_combined_minimum_size()
	var right_x: float = (_view().x - 4.0 * k) if _status_right < 0.0 else _status_right
	var top := 3.0 * k if _status_below < 0.0 else _status_below + 2.0 * k
	var at := Vector2(right_x, _chip_y(top)) if _chip_at.x < 0.0 else _chip_at
	players_chip.position = Vector2(at.x - sz.x, at.y)
	players_chip.size = sz
	if letters_button != null and letters_button.visible:  # lane letters-ui: same row, just left of the chip, same height
		var lsz: Vector2 = letters_button.get_combined_minimum_size()
		lsz.y = maxf(lsz.y, sz.y)
		letters_button.position = Vector2(players_chip.position.x - 3.0 * k - lsz.x, players_chip.position.y)
		letters_button.size = lsz

## Top of the badges' row for a speed line that starts at `top`.
func _chip_y(top: float) -> float:
	return top + float(status_label.get_line_height()) + 2.0 * GameTheme.ui_scale

## space-small-3: the place of the Letters button and the players badge when the speed line ends at `right_x` and hangs under
## `below`, or under the clock card and the resource box when they reach into it (a phone: the row lay over "Peaceful" and
## "room for 102"). No area = they are not shown (a game alone). The cards of the right column stand under it
## (ui/colony_hud.gd chip_rect), so it never asks where such a card is.
func chip_row(right_x: float, below: float) -> Rect2:
	if players_chip == null or not players_chip.visible:
		return Rect2()
	var k := GameTheme.ui_scale
	var sz: Vector2 = players_chip.get_combined_minimum_size()
	if letters_button != null and letters_button.visible:
		var lsz: Vector2 = letters_button.get_combined_minimum_size()
		sz = Vector2(sz.x + 3.0 * k + lsz.x, maxf(sz.y, lsz.y))
	var r := Rect2(Vector2(right_x - sz.x, _chip_y(below + 2.0 * k)), sz)
	var tops: Array = [_clock_card_rect(), _res_rect()]
	for i in tops.size():                # (twice: under the one it may reach the other)
		for t: Rect2 in tops:
			if t.has_area() and t.intersects(r):
				r.position.y = t.end.y + 2.0 * k
	return r

var _chip_moved := false                 # what main said last
var _chip_at := Vector2(-1.0, -1.0)      # the badges' right edge and top as place_chips chose them, -1 = right under the speed line

## Main, every frame after set_status_right / set_status_below: the badges stand in their own place, or in the nearest free
## one when a card lies there (a tall card on a low window). `moved` = main moved the speed line itself, and they go along.
## Acts on change only. (It also brings them back when the window gets narrower at the same scale: they stayed outside it.)
func place_chips(moved: bool) -> void:
	_chip_moved = moved
	var at := Vector2(-1.0, -1.0)
	if players_chip != null and players_chip.visible:
		at = _chip_spot(moved)
	if at != _chip_at:
		_chip_at = at
		_place_chip()
		_place_session_line()                    # (the session chip keeps clear of the badges)

var _chip_asked: Array = []              # the own place, the window and the cards of the last search, and what it found:
var _chip_found := Vector2.ZERO          # 20 us of 33 on a low window with a card in the way, each frame for the same answer

func _chip_spot(moved: bool) -> Vector2:
	var k := GameTheme.ui_scale
	var right := _status_right if moved and _status_right >= 0.0 else _view().x - 4.0 * k
	var r := chip_row(right, k if _status_below < 0.0 else _status_below)
	var hits := _chip_hits()
	var asked: Array = [r, _view(), hits]
	if asked != _chip_asked:
		_chip_asked = asked
		_chip_found = _chip_search(r, hits)
	return _chip_found

## Reads nothing but what it is given, the window and the side cards (they are in `hits`): _chip_spot remembers the answer.
func _chip_search(r: Rect2, hits: Array) -> Vector2:
	var k := GameTheme.ui_scale
	if _chip_free(r, hits):
		return Vector2(r.end.x, r.position.y)
	var rights: Array = [r.end.x]
	if _colony_hud != null and _colony_hud.has_method("side_rects"):
		for s: Rect2 in _colony_hud.side_rects():
			rights.append(s.position.x - 4.0 * k)      # left of the card or of the minimap
	var tops: Array = [r.position.y]
	for h: Rect2 in hits:
		tops.append(h.end.y + 2.0 * k)
	var best := Vector2(r.end.x, r.position.y)
	var far := INF
	for x: float in rights:
		for y: float in tops:
			if absf(y - r.position.y) < far and _chip_free(Rect2(Vector2(x - r.size.x, y), r.size), hits):
				far = absf(y - r.position.y)
				best = Vector2(x, y)
	return best

func _chip_free(r: Rect2, hits: Array) -> bool:
	return r.position.x >= 0.0 and r.end.y <= _view().y and not hits.any(func(h: Rect2) -> bool: return h.intersects(r))

## All the badges keep off, screen rects: the cards, the bars and the speed line.
func _chip_hits() -> Array:
	var all: Array = [_clock_card_rect(), _res_rect(), _goal_cards_rect(), _command_card_rect(), _area_menu_rect()]
	if status_label.is_visible_in_tree() and status_label.text != "":
		all.append(status_label.get_global_rect())
	if _clock_hud != null and _clock_hud.has_method("banner_rect"):
		all.append_array([_clock_hud.banner_rect(), _clock_hud.help_rect(), _clock_hud.build_dock_rect()])
	if _colony_hud != null and _colony_hud.has_method("side_rects"):
		all.append_array(_colony_hud.side_rects() + _colony_hud.bottom_rects() + [_colony_hud.menu_bar_rect()])
	var par := get_parent()
	var squads = par.get("squad_chips") if par != null else null
	if squads != null and is_instance_valid(squads):
		all.append_array(squads.strip_rects())
	return all.filter(func(h: Rect2) -> bool: return h.has_area())

## lane letters-ui: the letters controller hands its button over on joining a world (null on leaving). Shown with the
## players chip; the controller wires its click and badge.
func set_letters_button(b) -> void:
	if letters_button != null and is_instance_valid(letters_button) and letters_button != b:
		if letters_button.get_parent() == root:
			root.remove_child(letters_button)
		letters_button.visible = false
	letters_button = b
	if b != null and root != null:
		if b.get_parent() != null and b.get_parent() != root:
			b.get_parent().remove_child(b)
		if b.get_parent() == null:
			root.add_child(b)
		if panel != null and b.get_index() > panel.get_index():
			root.move_child(b, panel.get_index())        # v021-fixup: under the pause menu, like the players chip
		b.visible = false
		if not b.minimum_size_changed.is_connected(_place_chip):
			b.minimum_size_changed.connect(_place_chip)   # the badge coming or going re-places it (event, not per frame)
	_chip_visible()

## The chip's click (and anything else that wants it): the Players panel on the followed session.
func open_players() -> void:
	if not is_instance_valid(_sess):
		return
	if players_panel == null or not is_instance_valid(players_panel):
		players_panel = PlayersPanel.shared(self)
	players_panel.open(_sess)

static func roster_snapshot(list: Array) -> Dictionary:
	var out := {}
	for p in list:
		out[int(p.get("pid", 0))] = [PlayersPanel.name_of(p), bool(p.get("online", false)), bool(p.get("banned", false)),
			PlayersPanel.color_of(p)]
	return out

static func roster_sig(list: Array) -> String:
	var parts: Array = []
	for p in list:
		parts.append("%d:%d:%d:%d" % [int(p.get("pid", 0)), int(p.get("online", false)), int(p.get("banned", false)), int(p.get("color", 0))])
	return ",".join(parts)

## The toast for a roster change: "<name> joined", "<name> left", "<name> was removed by the host" (several in one
## line). `seen` = roster_snapshot() before, `list` = players_info() now, `removed` = pids the host removed here.
## My own row is never news.
static func roster_news(seen: Dictionary, list: Array, removed: Dictionary) -> String:
	return _news_text(roster_events(seen, list, removed))

## The same news as events: [[name, Color, verb], ...] (verb = "joined", "left", "was removed by the host";
## "is on the way: finding a place to land" for a row with "landing": its colony is not in the world yet).
static func roster_events(seen: Dictionary, list: Array, removed: Dictionary) -> Array:
	var out: Array = []
	var now := {}
	for p in list:
		var pid := int(p.get("pid", 0))
		now[pid] = true
		if bool(p.get("me", false)):
			continue
		var nm := PlayersPanel.name_of(p)
		var on := bool(p.get("online", false))
		var was: Array = seen.get(pid, [])
		var was_on := not was.is_empty() and bool(was[1])
		var banned_now := bool(p.get("banned", false)) and not (not was.is_empty() and bool(was[2]))
		if on and not was_on:
			# JOINSPREAD: the host's row of a friend whose colony is still finding a place to land (the sim says the same)
			out.append([nm, PlayersPanel.color_of(p), "is on the way: finding a place to land" if bool(p.get("landing", false)) else "joined"])
		elif was_on and not on:
			out.append([nm, PlayersPanel.color_of(p), "was removed by the host" if removed.has(pid) or banned_now else "left"])
	for pid in seen:
		var w: Array = seen[pid]
		if not now.has(pid) and bool(w[1]):
			var c: Color = w[3] if w.size() > 3 and w[3] is Color else PlayersPanel.color_of({"pid": pid})
			out.append([String(w[0]), c, "was removed by the host" if removed.has(pid) else "left"])
	return out

static func _news_text(ev: Array) -> String:
	var out: Array = []
	for e: Array in ev:
		out.append("%s %s" % [e[0], e[2]])
	return ", ".join(out)

## Toast parts for roster news: each name in its player's colour, the verb in the toast's own ink.
static func roster_news_parts(ev: Array) -> Array:
	var parts: Array = []
	for i in ev.size():
		parts.append([String(ev[i][0]), ev[i][1]])
		parts.append([String(ev[i][2]) + ("," if i < ev.size() - 1 else ""), null])
	return parts
