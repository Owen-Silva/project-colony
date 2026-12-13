extends CanvasLayer
## The "?" helper panel (F4 opens and closes it; Esc closes). A player asks how the game works; the question goes
## to Owen's helper proxy (server/helper/, contract server/helper/API.md), which asks Claude and sends back a short
## factual answer. Strategy questions get a fixed one-line refusal from the proxy.
##
## main.gd attaches it with one line (`helper = HelperPanel.attach(self)`) and counts it in `_modal()` so typing
## never moves the hero. Network calls never block a frame: the client steps once per frame while busy.
## The answers log lives only in memory for this session; nothing is written to disk except the install id.

const GameTheme = preload("res://ui/game_theme.gd")
const GameMenuBar = preload("res://ui/menu_bar.gd")
const Inventory = preload("res://ui/inventory.gd")
const HelperClient = preload("res://ui/helper/helper_client.gd")
const WorldSnapshot = preload("res://ui/helper/world_snapshot.gd")

const KEY := KEY_F4
const PANEL_W := 380              # art px (the HUD canvas is 640 x 360 art px)
const LOG_MIN := 60               # art px the answers log keeps on a very short screen
const LOG_MAX := 170
const FIT_MARGIN := 6
const STATUS_MAX_AGE := 60.0      # seconds before reopening the panel asks for fresh numbers
const AMBER := Color("#5e3424")
const DIM := Color(1, 1, 1, 0.72)
const WARN := Color(1.0, 0.55, 0.45)

## The player-facing privacy text. Each claim is enforced in code: what the game sends = HelperClient.start()
## (install id + question + the world summary from ui/helper/world_snapshot.gd, built only when you press Ask);
## "only what you can see" = WorldSnapshot reads your own colony and uses the renderer's fog/vision rules for
## anyone else, and never includes agreements or what letters say (WorldSnapshot.mail lists only my own letters,
## via Letters.visible_to, without their text); "never stores the summary" = server/helper never
## writes or logs `world` (test/player.test.js); what the server keeps and for how long = server/helper (questions table,
## never answers; hourly purge of rows older than 30 days).
const PRIVACY_TEXT := "Your question goes to Owen's server, which passes it to Claude, an AI made by Anthropic, " \
	+ "and sends back the answer. With it the game sends a random id for this copy of the game and a short text " \
	+ "summary of what's happening in your game right now (only what you can see; never what letters say). " \
	+ "Owen's server never stores the summary. It keeps your questions (never the answers) with that id so he can " \
	+ "review requests for more questions, and deletes each one after 30 days. Answers come from an AI and can be wrong."
const HOW_CLOSED := "How this works  +"   # v021-simp-names: the fold over PRIVACY_TEXT
const HOW_OPEN := "How this works  -"
const INTRO_TEXT := "Ask how something in Project Colony works, or why something happened. " \
	+ "The helper explains facts and rules; it won't pick strategy for you."

const MSG := {
	"offline": "Can't reach the helper. Check your internet connection and try again.",
	"timeout": "The helper took too long to answer. Try again.",
	"bad_response": "Something went wrong talking to the helper. Try again later.",
	"upstream": "The helper couldn't answer just now. Try again in a moment (that one didn't count).",
	"paused": "The helper is resting until the daily reset (00:00 UTC). Try again later.",
	"unavailable": "The helper is paused for now. Try again later.",
	"request_today": "You already sent a request today.",
}

var main                          # game/main.gd (null in some tests)
var client := HelperClient.new()
var events = WorldSnapshot.Events.new()   # my recent messages (main._update_hud feeds it; sent in "world")
var root: Control
var center: CenterContainer
var panel: PanelContainer
var log_scroll: ScrollContainer
var log_box: VBoxContainer
var edit: LineEdit
var ask_button: Button
var status_label: Label
var request_button: Button
var privacy_label: Label
var how_button: Button                # v021-simp-names: folds privacy_label (shut by default)

var remaining := -1               # -1 = not known yet
var limit := 0
var resets_at := 0                # unix seconds (UTC midnight)
var request_pending := false
var paused := false               # asks are refused right now (either reason)
var unavailable := false          # ...because the host switched it off (no reset time), not the daily budget
var last_error := ""
var _open := false
var _status_age := INF
var _queue: Array = []            # [path, fields] waiting for the client (one request at a time)
var _fit_key := ""

## One line in main.gd: `helper = HelperPanel.attach(self)`. Adds the panel under `main` and returns it.
static func attach(m: Node) -> CanvasLayer:
	var p: CanvasLayer = load("res://ui/helper/helper_panel.gd").new()
	p.main = m
	m.add_child(p)
	return p

func _init() -> void:
	layer = 8                     # the full screens' layer (console 9 and the pause menu 10 stay above)
	name = "HelperPanel"
	root = Control.new()
	root.name = "HelperRoot"
	GameTheme.apply(root).rescaled.connect(func(_s): _fit())
	root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(root)
	var dim := ColorRect.new()
	dim.color = Color(0.05, 0.03, 0.06, 0.45)
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	dim.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(dim)
	center = CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(center)
	panel = PanelContainer.new()
	panel.name = "HelperPanelBox"
	panel.theme_type_variation = &"GamePanel"
	panel.mouse_filter = Control.MOUSE_FILTER_STOP
	center.add_child(panel)
	var col := VBoxContainer.new()
	GameTheme.set_sep(col, 4)
	GameTheme.set_min(col, Vector2(PANEL_W, 0))
	panel.add_child(col)

	var top := HBoxContainer.new()
	GameTheme.set_sep(top, 6)
	col.add_child(top)
	var title := _label(top, "? Helper", 2)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var close_b := _button(top, "x", close)
	close_b.name = "HelperClose"
	close_b.tooltip_text = "Close (F4 or Esc)"

	_wrapped(col, INTRO_TEXT, DIM, PANEL_W)

	var log_card := PanelContainer.new()
	log_card.theme_type_variation = &"ResourceBar"
	log_card.size_flags_vertical = Control.SIZE_EXPAND_FILL
	col.add_child(log_card)
	log_scroll = ScrollContainer.new()
	log_scroll.name = "HelperLog"
	log_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	log_card.add_child(log_scroll)
	log_box = VBoxContainer.new()
	log_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	GameTheme.set_sep(log_box, 4)
	log_scroll.add_child(log_box)
	# A wrapped label gets its real height a frame or two after it is added, so the deferred scroll alone can stop
	# one line short (the newest line half hidden). Follow the end whenever the log's range grows.
	log_scroll.get_v_scroll_bar().changed.connect(_scroll_end)

	var row := HBoxContainer.new()
	GameTheme.set_sep(row, 4)
	col.add_child(row)
	edit = LineEdit.new()
	edit.name = "HelperQuestion"
	edit.placeholder_text = "Ask about a building, a rule, or why something happened"
	edit.max_length = HelperClient.QUESTION_MAX
	edit.context_menu_enabled = false
	edit.caret_blink = true
	edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	GameTheme.set_font(edit, 1)
	edit.text_submitted.connect(func(_s: String): ask(edit.text))
	row.add_child(edit)
	ask_button = _button(row, "Ask", func(): ask(edit.text))
	ask_button.name = "HelperAsk"

	var srow := HBoxContainer.new()
	GameTheme.set_sep(srow, 6)
	col.add_child(srow)
	status_label = _label(srow, "", 1)
	status_label.name = "HelperStatus"
	status_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	status_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	GameTheme.set_min(status_label, Vector2(PANEL_W - 110, 0))
	request_button = _button(srow, "Request more", request_more)
	request_button.name = "HelperRequestMore"
	request_button.tooltip_text = "Ask Owen for more questions. He sees your questions from the last 7 days."
	request_button.visible = false

	# v021-simp-names: the privacy paragraph (word for word) folds behind "How this works", shut until pressed.
	how_button = _button(col, HOW_CLOSED, toggle_how)
	how_button.name = "HelperHowItWorks"
	how_button.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	privacy_label = _wrapped(col, PRIVACY_TEXT, DIM, PANEL_W)
	privacy_label.name = "HelperPrivacy"
	privacy_label.visible = false

	root.visible = false
	client.finished.connect(_on_result)
	set_process(false)

func _ready() -> void:
	var url := _arg_url()
	if url != "":
		client.base_url = url
	get_viewport().size_changed.connect(_fit)
	_render_status()
	_hook_more.call_deferred()   # main builds its menu bar after attaching us

## v021-simp-names: More > "Ask the helper (F4)" opens the helper the same way F4 does.
func _hook_more() -> void:
	if main == null or not is_instance_valid(main):
		return
	var bar = main.get("menu_bar")
	if bar != null and bar.has_signal("more_pressed") and not bar.more_pressed.is_connected(_on_more_action):
		bar.more_pressed.connect(_on_more_action)

func _on_more_action(action: String) -> void:
	if action == "helper" and not _open and can_open():
		open()

## "How this works": shows / folds the privacy paragraph and refits the panel.
func toggle_how() -> void:
	privacy_label.visible = not privacy_label.visible
	how_button.text = HOW_OPEN if privacy_label.visible else HOW_CLOSED
	_fit_key = ""
	_fit.call_deferred()

# --- Public API -----------------------------------------------------------------------------------

func is_open() -> bool:
	return _open

func open() -> void:
	if _open:
		return
	_open = true
	root.visible = true
	_fit_key = ""
	_fit()
	if _status_age > STATUS_MAX_AGE:
		_send("/v1/status", {})
	_render_status()
	edit.grab_focus.call_deferred()

func close() -> void:
	if not _open:
		return
	_open = false
	root.visible = false
	edit.release_focus()

func toggle() -> void:
	if _open:
		close()
	elif can_open():
		open()

## Opens only over the playing world: not on the title, not over the pause menu, console or another modal screen.
func can_open() -> bool:
	if main == null:
		return true
	if not bool(main.get("playing")):
		return false
	var title = main.get("title")
	if title != null and title.visible:
		return false
	return not main._modal()

## The "world" an ask sends (ui/helper/world_snapshot.gd): what is really going on in my game, at most
## HelperClient.WORLD_MAX characters; "" (no world key sent) without a game or when it can't be built.
func world_text() -> String:
	if main == null or not is_instance_valid(main):
		return ""
	# Untyped on purpose: if building it ever hits a script error the call returns null, and the question must
	# still go (with no world key) rather than abort ask().
	var w = WorldSnapshot.new().build(main, events)
	if typeof(w) != TYPE_STRING:
		return ""
	return w if w.length() <= HelperClient.WORLD_MAX else w.substr(0, HelperClient.WORLD_MAX)

## Sends the question (trimmed, at most 400 characters). Ignored while a question is on its way.
func ask(text: String) -> void:
	var q := HelperClient.clean_question(text)
	if q == "" or _asking():
		return
	edit.text = ""
	_add_entry("You", q, AMBER)
	var fields := {"question": q}
	var w := world_text()
	if w != "":
		fields["world"] = w
	_send("/v1/ask", fields)
	_render_status()

func request_more() -> void:
	if _busy_with("/v1/request-more"):
		return
	_send("/v1/request-more", {})
	_render_status()

# --- Input ---------------------------------------------------------------------------------------

## While open: F4 / Esc close it before the text box or main see them.
func _input(e: InputEvent) -> void:
	if not _open or not (e is InputEventKey) or not e.pressed or e.echo:
		return
	if e.physical_keycode == KEY or e.physical_keycode == KEY_ESCAPE:
		close()
		get_viewport().set_input_as_handled()

## Closed: F4 opens it. Open: every other key stops here, so main's shortcuts (1-9, M, P...) stay quiet
## underneath while the text box isn't focused. (This node is main's child, so it sees input first.)
func _unhandled_input(e: InputEvent) -> void:
	if not (e is InputEventKey):
		return
	if _open:
		get_viewport().set_input_as_handled()
		return
	if e.pressed and not e.echo and e.physical_keycode == KEY and can_open():
		open()
		get_viewport().set_input_as_handled()

# --- Network -------------------------------------------------------------------------------------

func _process(delta: float) -> void:
	_status_age += delta
	if client.busy():
		client.poll(delta)
	elif not _queue.is_empty():
		_next()
	if not client.busy() and _queue.is_empty():
		set_process(false)

func _send(path: String, fields: Dictionary) -> void:
	_queue.append([path, fields])
	if not client.busy():
		_next()
	set_process(true)

func _next() -> void:
	var item: Array = _queue.pop_front()
	client.start(String(item[0]), item[1])

func _asking() -> bool:
	return _busy_with("/v1/ask")

func _busy_with(path: String) -> bool:
	if client.busy() and client._path.ends_with(path):
		return true
	for it in _queue:
		if String(it[0]) == path:
			return true
	return false

## Every response lands here (also the failures: offline, timeout, server errors).
func _on_result(r: Dictionary) -> void:
	var path := String(r.get("path", ""))
	var d: Dictionary = r.get("data", {})
	var err := String(r.get("error", ""))
	_take_numbers(d)
	last_error = err
	if path.ends_with("/v1/status"):
		if bool(r.get("ok", false)):
			_status_age = 0.0
			paused = bool(d.get("paused", false))
			unavailable = paused and bool(d.get("unavailable", false))
	elif path.ends_with("/v1/ask"):
		if bool(r.get("ok", false)):
			_status_age = 0.0
			paused = false
			unavailable = false
			_add_entry("Helper", String(d.get("answer", "")), Color.WHITE)
		elif err == "burst":
			_add_entry("Helper", "One question every %d seconds, please. Try again in a moment." \
				% maxi(1, int(d.get("retry_after", 3))), WARN)
		elif err == "limit":
			_add_entry("Helper", _limit_text(), WARN)
		elif err == "bad_request":
			_add_entry("Helper", String(d.get("message", "That question couldn't be sent.")), WARN)
		else:
			if err == "paused" or err == "unavailable":
				paused = true
				unavailable = err == "unavailable"
			_add_entry("Helper", String(MSG.get(err, MSG.bad_response)), WARN)
	elif path.ends_with("/v1/request-more"):
		if bool(r.get("ok", false)):
			request_pending = true
			_add_entry("Helper", "Request sent. Owen reviews these by hand; if he approves, your limit goes back up.", Color.WHITE)
		elif err == "not_at_limit":
			_add_entry("Helper", "You still have questions left today, so there's nothing to request yet.", WARN)
		else:
			_add_entry("Helper", String(MSG.get(err, MSG.bad_response)), WARN)
	_render_status()

func _take_numbers(d: Dictionary) -> void:
	if d.has("remaining"):
		remaining = int(d.remaining)
	if d.has("limit"):
		limit = int(d.limit)
	if d.has("resets_at"):
		resets_at = int(d.resets_at)
	if d.has("request_pending"):
		request_pending = bool(d.request_pending)

# --- View ----------------------------------------------------------------------------------------

func _render_status() -> void:
	if status_label == null:
		return
	var asking := _asking()
	ask_button.disabled = asking
	var t := ""
	var col := DIM
	if asking:
		t = "Thinking..."
	elif client.busy() or not _queue.is_empty():
		t = "Checking..."
	elif paused:
		t = "The helper is paused for now. Try again later." if unavailable else "The helper is resting until the daily reset."
		col = WARN
	elif remaining < 0:
		t = "Offline: can't reach the helper." if last_error in ["offline", "timeout"] else "Questions left today: checking..."
		col = WARN if last_error in ["offline", "timeout"] else DIM
	elif remaining == 0:
		t = "No questions left today (resets in %s)." % _reset_in()
		if request_pending:
			t += " Request sent: waiting for Owen."
		col = WARN
	else:
		t = "%d of %d questions left today (resets in %s)." % [remaining, limit, _reset_in()]
	status_label.text = t
	status_label.modulate = col
	request_button.visible = remaining == 0 and not request_pending and not paused
	request_button.disabled = _busy_with("/v1/request-more")

func _limit_text() -> String:
	var t := "You've used today's %d questions. They come back in %s." % [maxi(limit, 0), _reset_in()]
	if request_pending:
		return t + " Your request for more is waiting for Owen."
	return t + " If you need more to learn the game, press Request more."

func _reset_in() -> String:
	if resets_at <= 0:
		return "a while"
	var s := maxi(0, resets_at - int(Time.get_unix_time_from_system()))
	var h := s / 3600
	var m := (s % 3600) / 60
	return "%dh %02dm" % [h, m] if h > 0 else "%d min" % maxi(1, m)

func _add_entry(who: String, text: String, color: Color) -> void:
	var l := _wrapped(log_box, "%s: %s" % [who, ascii_fold(text)], color, PANEL_W - 24)
	l.name = "Entry%d" % log_box.get_child_count()
	_scroll_end.call_deferred()

func _scroll_end() -> void:
	if log_scroll != null and log_scroll.is_inside_tree():
		log_scroll.scroll_vertical = int(log_scroll.get_v_scroll_bar().max_value)

## Keep the panel above the menu bar at every size; the answers log takes the height that is left.
func _fit() -> void:
	if root == null or not root.is_inside_tree():
		return
	var vp := root.get_viewport().get_visible_rect().size
	var k := float(GameTheme.scale_for(vp))
	var reserve := GameMenuBar.reserve_px(vp)
	var other := panel.get_combined_minimum_size().y - log_scroll.custom_minimum_size.y
	var key := "%s|%d" % [vp, int(other)]
	if key == _fit_key:
		return
	_fit_key = key
	center.offset_bottom = -reserve   # the root still covers the bar: no menu opens under the helper
	log_scroll.get_v_scroll_bar().custom_minimum_size.x = Inventory.SCROLLBAR_W * k
	var avail := vp.y - reserve - 2.0 * FIT_MARGIN * k - other
	log_scroll.custom_minimum_size = Vector2(0, floorf(clampf(avail, LOG_MIN * k, LOG_MAX * k)))

func _label(parent: Control, text: String, k: int) -> Label:
	var l := Label.new()
	l.text = text
	GameTheme.set_font(l, k)
	parent.add_child(l)
	return l

func _wrapped(parent: Control, text: String, color: Color, width_art: int) -> Label:
	var l := _label(parent, text, 1)
	GameTheme.set_min(l, Vector2(width_art, 0))   # a known width from the start (autowrap)
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	l.modulate = color
	return l

func _button(parent: Control, text: String, cb: Callable) -> Button:
	var b := Button.new()
	b.text = text
	b.theme_type_variation = &"GameButton"
	b.focus_mode = Control.FOCUS_NONE
	b.pressed.connect(cb)
	parent.add_child(b)
	return b

func _arg_url() -> String:
	for a in OS.get_cmdline_user_args() + OS.get_cmdline_args():
		if String(a).begins_with("--helper-url="):
			return String(a).substr(13)
	return ""

## The game's pixel font is ASCII only: fold the usual typography, drop control characters, and show "?" for the rest.
static func ascii_fold(s: String) -> String:
	const MAP := {"‘": "'", "’": "'", "“": "\"", "”": "\"", "–": "-", "—": "-",
		"…": "...", "×": "x", "→": "->", "←": "<-", "•": "-", " ": " ", "−": "-",
		"≤": "<=", "≥": ">=", "·": "·", "é": "é"}
	var out := ""
	for c in s:
		var code := c.unicode_at(0)
		if code == 10:
			out += "\n"
		elif code == 9:
			out += " "
		elif code < 32 or code == 127:
			continue
		elif code < 127:
			out += c
		elif MAP.has(c):
			out += String(MAP[c])
		else:
			out += "?"
	return out
