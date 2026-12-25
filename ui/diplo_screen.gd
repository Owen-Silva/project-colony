extends CanvasLayer
## civs-b2: the Diplomacy desk: letters, trade deals, counter-offers, peace and alliances with the
## other players on one screen. Opened by L, the Letters button and "Deals" on a player's row; ui/letters/letters_ui.gd
## owns it. Left: every other player with what stands between you and how many things wait for your answer. Right: one
## thread with the chosen player (ui/diplo/thread_view.gd), or the deal form (ui/diplo/deal_form.gd). The "Letters" tab
## holds the mailbox (ui/letters/mailbox.gd), embedded. The "Civilizations" tab (civs-c2, ui/diplo/civ_view.gd) holds
## the agreements with the AI civilizations; in single player (`solo`, owned by game/main.gd) the desk is that page alone.
##
## Reads the sim only; every change goes out through `enq` as a command. Open: three int compares a frame, words that
## run with the clock twice a second, the road search 2 ms a frame while one is on. Closed: no processing at all.

const Commands = preload("res://sim/commands.gd")
const Deals = preload("res://sim/deals.gd")
const Rel = preload("res://sim/army/relations.gd")
const GameTheme = preload("res://ui/game_theme.gd")
const EUI = preload("res://ui/econ/econ_ui.gd")
const LettersView = preload("res://ui/letters/letters_view.gd")
const Contract = preload("res://ui/contract.gd")
const PlayersPanel = preload("res://ui/players_panel.gd")
const Words = preload("res://ui/diplo/deal_words.gd")
const WayFinder = preload("res://ui/diplo/way_finder.gd")
const ThreadView = preload("res://ui/diplo/thread_view.gd")
const DealForm = preload("res://ui/diplo/deal_form.gd")
const CivView = preload("res://ui/diplo/civ_view.gd")
const CivWords = preload("res://ui/diplo/civ_words.gd")
const DeskPhone = preload("res://ui/diplo/desk_phone.gd")

const PANEL_ART := Vector2(516, 296)
const TOP_ART := 56.0         # the toasts keep the strip above it
const EDGE_ART := 8.0
const THUMB_PX := 44.0        # A14: Close on a phone, screen px each way
const PHONE_PX := 600.0       # a window with a side shorter than this is a phone, held upright or on its side
const TOP_MOST := 0.35        # the desk never starts lower than this part of the screen
const MAP_ART := 116.0        # the minimap's column on the right
const LEFT_ART := 142.0
const CLOSE_ART := 15.0       # EUI.button's own height
const CLOSE_BOXES: Array[StringName] = [&"normal", &"hover", &"pressed", &"focus", &"disabled"]
const LIVE_S := 0.5
const PACT_REST_MS := 2000
const AGO_TICKS := LettersView.HOUR_TICKS       # the "N game hours ago" words move on once a game hour
const T_BANNED := "That player is banned, so you can't make a deal with them."   # net/session.gd T_DEAL_BANNED

signal write(pid: int)
signal closed

var root: Control
var panel: PanelContainer
var tab_players: Button
var tab_letters: Button
var letters_btn: Control = null    # look-fix: the resource bar's Letters button (letters_ui sets it)
var tab_civs: Button
var close_btn: Button
var players_box: Control
var letters_box: VBoxContainer
var rows_box: VBoxContainer
var head: HBoxContainer
var head_name: Label
var head_state: Label
var thread_part: VBoxContainer
var thread_sc: ScrollContainer
var write_btn: Button
var offer_btn: Button
var pact_box: HBoxContainer
var why: Label                    # why no letter's gift or deal can go now: over Write / Offer only
var pact_part: VBoxContainer
var pact_why: Label               # the same for peace and alliance: over their own buttons
var nobody: Label

var finder := WayFinder.new()
var view := ThreadView.new()
var form: DealForm
var civs: CivView
var phone: DeskPhone          # the desk in a window narrower than itself
var solo := false             # single player: no players, no letters
var mailbox = null
var log_ = null               # ui/diplo/pact_log.gd (letters_ui's)
var sim_fn: Callable
var infos_fn: Callable        # the session's players_info rows
var roster_fn: Callable
var enq: Callable
var sim = null
var me := -1
var pid := -1                 # the chosen player (-1 = there is nobody)
var tab := "players"
var rows := {}                # pid -> the row's button
var row_builds := 0           # tests
var _open := false
var _top := 0.0               # where the open desk's top edge stands, screen px
var _top_for := Vector2.ZERO   # the window size it was measured for (ZERO = measure)
var _top_n := 0                # frames still to measure: after a resize the HUD needs a moment to lie down again
var _infos := {}              # pid -> players_info row
var _vd := -2
var _vl := -2
var _vp := -2
var _vc := -2
var _t := 0.0
var _rows_seen: Array = []
var _head_seen: Array = []
var _thread_seen: Array = []
var _pact_ask := -1
var _pact_rest := 0           # msec a pact button was pressed (0 = none)
var _read_asked := {}
var _scroll_to := -1
var _scroll_n := 0
var _slim := 0.0              # its box is drawn this many px in from its top and bottom
var _slim_of: StyleBox = null  # and made from this one
var _least := 0.0             # Close is at least this many screen px each way
var news: Control            # the strip news stands in while it is on the desk
var _below := false           # letters may have come in under the part of the thread the player is reading
var _read_at := -1            # where the page stood when they were last looked for

func _init() -> void:
	name = "DiploScreen"
	layer = 12
	root = Control.new()
	root.name = "Desk"
	GameTheme.apply(root)
	root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(root)
	panel = PanelContainer.new()
	panel.name = "Panel"
	panel.theme_type_variation = &"GamePanel"
	panel.mouse_filter = Control.MOUSE_FILTER_STOP
	panel.add_to_group(&"banner_dodge")
	panel.add_to_group(&"toast_over")    # ui-left 5: news with no clear spot stands on the desk, not half behind it
	root.add_child(panel)
	root.resized.connect(_place)
	var col := EUI.vbox(panel, 4)
	var top := EUI.hbox(col, 4)
	top.name = "Header"
	EUI.label(top, "Diplomacy", 2)
	var gap := Control.new()
	GameTheme.set_min(gap, Vector2(6, 0))
	top.add_child(gap)
	tab_players = _tab(top, "Players", func(): show_tab("players"))
	tab_letters = _tab(top, "Letters", func(): show_tab("letters"))
	tab_civs = _tab(top, "Civilizations", func(): show_tab("civs"))
	EUI.spacer(top)
	EUI.note(top, "L or Esc close")
	close_btn = EUI.button(top, "Close")
	close_btn.name = "DeskClose"
	close_btn.pressed.connect(close)
	# nits-2: long news with no free spot stands on the desk: ui/hud.gd opens this strip for it (where: _news_slot).
	news = Control.new()
	news.name = "NewsRoom"
	news.mouse_filter = Control.MOUSE_FILTER_IGNORE
	news.visible = false
	col.add_child(news)

	var body := EUI.hbox(col, 6)
	players_box = body
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	rows_box = EUI.scroll(body, Vector2(LEFT_ART, 0))
	rows_box.name = "Rows"
	GameTheme.set_sep(rows_box, 2)
	(rows_box.get_parent() as Control).size_flags_horizontal = Control.SIZE_FILL
	var right := EUI.vbox(body, 3)
	right.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head = EUI.hbox(right, 4)
	nobody = EUI.note(right, "There are no other players in this world yet.")
	nobody.name = "Nobody"
	thread_part = EUI.vbox(right, 3)
	thread_part.size_flags_vertical = Control.SIZE_EXPAND_FILL
	view.list = EUI.scroll(thread_part)
	view.list.name = "Thread"
	GameTheme.set_sep(view.list, 3)
	thread_sc = view.list.get_parent()
	view.finder = finder
	view.send = _send
	view.counter.connect(open_form)
	# first-hour (12-23): two halves, each line over the buttons it is about ("your couriers are on the road" stood
	# over the alliance buttons too and read as if it stopped them)
	var foot := EUI.hbox(thread_part, 6)
	var offer_part := EUI.vbox(foot, 3)
	offer_part.name = "OfferPart"
	offer_part.alignment = BoxContainer.ALIGNMENT_END
	offer_part.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	why = Words.wrap(offer_part, "", 155)
	why.name = "DeskWhy"
	var btns := EUI.hbox(offer_part, 3)
	write_btn = EUI.button(btns, "Write a letter", 17)
	write_btn.name = "WriteLetter"
	write_btn.pressed.connect(func(): write.emit(pid))
	offer_btn = EUI.button(btns, "Offer a deal", 17)
	offer_btn.name = "OfferDeal"
	offer_btn.pressed.connect(func(): open_form(0))
	pact_part = EUI.vbox(foot, 3)
	pact_part.name = "PactPart"
	pact_part.alignment = BoxContainer.ALIGNMENT_END
	pact_part.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	pact_why = Words.wrap(pact_part, "", 155)
	pact_why.name = "PactWhy"
	pact_box = EUI.hbox(pact_part, 3)
	pact_box.name = "PactButtons"
	form = DealForm.new(right)
	form.finder = finder
	form.send = _send
	form.done.connect(_form_done)

	letters_box = EUI.vbox(col, 4)
	letters_box.name = "LettersTab"
	letters_box.size_flags_vertical = Control.SIZE_EXPAND_FILL
	letters_box.visible = false
	civs = CivView.new(col)
	civs.send = _send
	civs.badge = _badge
	phone = DeskPhone.new(panel, top, [players_box, letters_box, civs.box], [rows_box.get_parent(), civs.rows_box.get_parent()],
			[form.box, civs.form.box])
	root.visible = false
	set_process(false)

## Godot turns processing on at READY for any script with _process.
func _ready() -> void:
	set_process(_open)

func _tab(parent: Control, text: String, f: Callable) -> Button:
	var b := EUI.button(parent, text)
	b.name = "Tab" + text
	b.toggle_mode = true
	GameTheme.set_min(b, Vector2(56, 15))
	b.pressed.connect(f)
	return b

## The mailbox lives in the "Letters" tab (its own code, its own window put away).
func hold_mailbox(m) -> void:
	mailbox = m
	m.embed(letters_box)
	m.thread.connect(func(p): select(p))

# --- Public API --------------------------------------------------------------------------------------------------------

## p_pid -1 = the player with the newest thing for me, else the last one looked at.
func open(p_me: int, p_pid := -1, p_tab := "players") -> void:
	sim = sim_fn.call()
	if sim == null:
		return
	me = p_me
	finder.clear()
	_forget()
	_read_infos()
	if not _open:
		_top_for = Vector2.ZERO
	_open = true
	root.visible = true
	_place()
	pid = p_pid if p_pid in others() else _first()
	set_process(true)
	show_tab(p_tab)
	_veil_letters()

func close() -> void:
	if not _open:
		return
	_open = false
	set_process(false)
	form.close()
	civs.close()
	if mailbox != null:
		mailbox.close()
	finder.clear()
	EUI.clear(view.list)
	root.visible = false
	_veil_letters()
	var b := _hud_banner()
	if b != null:
		_veil(b, false)
	closed.emit()

func is_open() -> bool:
	return _open

## Esc: the deal form goes back to the thread first, then the desk closes.
func escape() -> void:
	if tab == "players" and form.is_open():
		form.close()
	elif tab == "civs" and civs.form.is_open():
		civs.form.close()
	else:
		close()

func show_tab(t: String) -> void:
	if t != tab:
		phone.top()
	tab = "civs" if solo else (t if t in ["letters", "civs"] else "players")
	for b in [tab_players, tab_letters, tab_civs]:
		b.visible = not solo
	tab_civs.set_pressed_no_signal(tab == "civs")
	tab_players.set_pressed_no_signal(tab == "players")
	tab_letters.set_pressed_no_signal(tab == "letters")
	players_box.visible = tab == "players"
	letters_box.visible = tab == "letters"
	if tab == "civs":
		finder.drop()
		form.close()
		if mailbox != null:
			mailbox.close()
		if not civs.box.visible:
			civs.open(sim, me, not solo)
	else:
		civs.close()
	if tab == "civs":
		pass
	elif tab == "letters":
		form.close()
		if mailbox != null:
			mailbox.open(sim, me, roster_fn.call(), enq, mailbox.tab)
	else:
		if mailbox != null:
			mailbox.close()
		_thread_seen = []
	refresh()

## The civilizations page, at civilization c (-1 = whoever needs me most).
func show_civ(c := -1) -> void:
	if not _open:
		return
	show_tab("civs")
	if c >= 0:
		civs.select(c)

func select(p: int) -> void:
	if not p in others():
		return
	if p != pid:
		_rows_seen = []                 # the player's own click: drawn now, held or not
	pid = p
	if rows.has(p):
		rows[p].set_pressed_no_signal(true)      # a click on the chosen row switched its mark off
	_pact_ask = -1
	_pact_rest = 0
	finder.drop()
	form.close()
	_thread_seen = []
	if tab != "players":
		show_tab("players")
	else:
		refresh()

## The deal form: a new offer (0), or a counter-offer to deal `answer_to`.
func open_form(answer_to: int) -> void:
	if pid < 0:
		return
	finder.drop()
	thread_part.visible = false
	form.open(sim, me, pid, _name(pid), answer_to, stop_text(pid))

## The other players with a colony slot in this world, in order.
func others() -> Array:
	var out: Array = []
	for p in _infos:
		if p != me and p < sim.players.size():
			out.append(p)
	return out

## Why nothing can be agreed with p at all ("" = it can).
func stop_text(p: int) -> String:
	return T_BANNED if bool(_infos.get(p, {}).get("banned", false)) else ""

## Things of p's that wait for my answer: their offers, and peace or an alliance they offer.
func waiting(p: int) -> int:
	var n := 0
	var ds = sim.get("deals")            # null until the first deal of a world
	if ds != null:
		for d in ds.incoming(me):
			if int(Deals.theirs(d, me).get("pid", -1)) == p:
				n += 1
	for row in pact(p).get("buttons", []):
		if String(row[1]) == "accept":
			n += 1
	return n

## The players panel's own view of what stands between us ({} = nothing to say).
func pact(p: int) -> Dictionary:
	return {} if sim.get("relations") == null else PlayersPanel.pact_view(sim, me, p, stop_text(p) != "")

## Is the pact with p about towns on other planets too? Then what stands between us is said and pressed here all the same,
## whoever has a colony on the planet on this screen. `v` = pact(p).
func _pact_afar(p: int, v: Dictionary) -> bool:
	if v.is_empty():
		return false
	var r = sim.relations
	return r.lead != null or (r.towns_away & (1 << me | 1 << p)) != 0

## Why a new offer to p can't be started now ("" = the form opens). The sim is asked about an offer of a map with no
## road: what it says about the road is left out, the form finds that.
func offer_stop(p: int) -> String:
	if stop_text(p) != "":
		return stop_text(p)
	if not LettersView.has_colony(sim, me):      # lane space2: letters and deals are carried from colony to colony
		return Contract.NO_COLONY + "."
	if not LettersView.has_colony(sim, p):
		return "%s has no colony on this world yet." % _name(p)
	var no: String = Words.engine(sim).offer_refusal(sim, me, Commands.deal_offer(int(sim.tick), p, "", 0, "", 0, 1, 0, "", 0, []))
	return "" if WayFinder.is_foot_road(no, Words.sim_name(sim, p)) else no

static func _version(s) -> int:
	var ds = s.get("deals")
	return int(ds.version) if ds != null else -1

func refresh() -> void:
	if not _open:
		return
	phone.due = true
	_vd = _version(sim)
	var lt = LettersView.letters_of(sim)
	_vl = int(lt.version) if lt != null else -1
	_vp = int(log_.count) if log_ != null else 0
	_vc = CivView.version(sim)
	var n := CivWords.waiting(sim, me)
	tab_civs.text = "Civilizations" if n == 0 else "Civilizations (%d)" % n
	if tab == "civs":
		civs.refresh()
	if tab != "players":
		return
	if not pid in others():
		pid = _first()
	_rows()
	_head()
	if form.is_open():
		form.stop = stop_text(pid)
		form.refresh()
	else:
		_thread()

# --- Internals ---------------------------------------------------------------------------------------------------------

func _process(dt: float) -> void:
	var s = sim_fn.call()
	if s == null:
		close()
		return
	if s != sim:                      # the world was loaded again under the open desk
		sim = s
		finder.clear()
		_forget()
		_read_infos()
		form.close()
		civs.close()
		show_tab(tab)
	_place()
	if _scroll_n > 0:
		_scroll_n -= 1
		thread_sc.scroll_vertical = _scroll_to
	_t += dt
	var lt = s.get("letters")
	if _version(s) != _vd or (int(lt.version) if lt != null else -1) != _vl \
			or (log_ != null and int(log_.count) != _vp) or CivView.version(s) != _vc or civs.due():
		refresh()
	elif _t >= LIVE_S:
		_t = 0.0
		_read_infos()
		refresh()
	if finder.busy() and finder.step():
		if form.is_open():
			form.refresh()
		else:
			view.live()
	if phone.step():
		_place()
	if _below and _scroll_n == 0 and tab == "players" and not form.is_open() and _page().scroll_vertical != _read_at:
		_read(false)

func _forget() -> void:
	_rows_seen = []
	_head_seen = []
	_thread_seen = []
	_pact_ask = -1
	_pact_rest = 0
	_read_asked = {}
	view.mode_of = {}

func _read_infos() -> void:
	_infos = {}
	for p in infos_fn.call():
		_infos[int(p.get("pid", -1))] = p

func _name(p: int) -> String:
	return LettersView.name_of(sim, p, roster_fn.call())

func _send(cmd: Dictionary) -> void:
	if enq.is_valid():
		enq.call(cmd)

func _form_done() -> void:
	thread_part.visible = pid >= 0
	_thread_seen = []
	if _open:
		refresh()

## Who to show first: the newest unread letter's sender, else the newest offer waiting for me, else
## who said yes or broke a pact since I last looked, else the last one.
func _first() -> int:
	var o := others()
	var lt = LettersView.letters_of(sim)
	if lt != null:
		for l in lt.inbox(me):
			if not bool(l.read) and int(l.from) in o:
				return int(l.from)
			break
	for p in o:
		if waiting(p) > 0:
			return p
	for p in o:
		if log_ != null and log_.unseen.has(p):
			return p
	if pid in o:
		return pid
	return int(o[0]) if not o.is_empty() else -1

## The desk's top edge in screen px. ui-left 4 and 5: under the clock card when the card stands over the desk's
## columns (a storm warning makes the card a line taller), and low enough that a line of news fits between the
## resource bar and the desk. TOP_ART when there is nothing to keep clear of.
func _top_px(k: float, x: float) -> float:
	var top := TOP_ART * k
	var n := get_parent()
	while n != null and not ("hud_survival" in n and "hud" in n):
		n = n.get_parent()
	if n == null:
		return top
	var sh = n.get("hud_survival")
	if sh != null and is_instance_valid(sh) and sh.has_method("card_rect"):
		var c: Rect2 = sh.card_rect()
		if c.has_area() and c.end.x + 2.0 * k > x:
			top = maxf(top, c.end.y + 3.0 * k)
		if sh.has_method("banner_rect") and (sh.banner_rect() as Rect2).has_area():
			# the STORAGE FULL banner fills that strip: cover it whole (news goes beside the desk), never cut it in half
			var b: Rect2 = sh.banner_rect()
			return ceilf(minf(maxf(top, minf(b.position.y, top + 4.0 * k)), root.size.y * TOP_MOST))
	var hd = n.get("hud")
	if hd != null and is_instance_valid(hd) and hd.has_method("toast_line_end"):
		top = maxf(top, hd.toast_line_end() + 3.0 * k)
	return ceilf(minf(top, root.size.y * TOP_MOST))

## join-wait: the open desk keeps the place it was opened at. It moved when something over it came or went (the STORAGE
## FULL banner, a storm warning, a multiplayer line that takes a second row), so a click landed beside the button.
## Measured when it opens and when the game window changes size.
func _held_top(k: float, x: float) -> float:
	if _top_for != root.size:
		_top_n = 1 if _top_for == Vector2.ZERO else 3
		_top_for = root.size
	if _top_n > 0:
		_top_n -= 1
		_top = _top_px(k, x)
	return _top

## Also run while the desk is open (_process): the game window may change size.
func _place() -> void:
	var k := float(GameTheme.scale_for(root.size))
	if root.size.x <= 0:
		return
	var art := root.size / k
	var w := minf(PANEL_ART.x, art.x - EDGE_ART - MAP_ART)
	var x := maxf(EDGE_ART, floorf((art.x - MAP_ART - w) / 2.0))
	var tall := PANEL_ART.y
	# under 320 px (the smallest window the game is made for) it is a test window: the desktop page, as in colony_hud.gd
	var narrow := w < PANEL_ART.x and art.x >= 320.0
	if narrow:                        # no room beside the minimap: the desk stands over it, as tall as the window lets it
		w = minf(PANEL_ART.x, art.x - 2.0 * EDGE_ART)
		x = floorf((art.x - w) / 2.0)
		tall = art.y
	var least := THUMB_PX if minf(root.size.x, root.size.y) < PHONE_PX and root.size.x >= 320.0 else 0.0
	if least != _least:
		_least = least
		phone.anew()
		GameTheme.set_min(close_btn, Vector2(least / k, maxf(CLOSE_ART, least / k)))
		for b: Button in [tab_players, tab_letters, tab_civs]:      # beside the taller Close the tabs keep their own height
			b.size_flags_vertical = Control.SIZE_SHRINK_CENTER if least > 0.0 else Control.SIZE_FILL
	if _open:
		phone.place(narrow, w * k)
		_news_slot()
		_slim_close()
	var top := _held_top(k, x * k)
	var at := Vector2(x * k, top)
	var sz := Vector2(w * k, minf(tall * k, root.size.y - top - EDGE_ART * k))
	if panel.position != at or panel.size != sz:
		panel.position = at
		panel.size = sz
		_veil_letters()
	var b = _hud_banner()
	if b != null:
		_veil(b, _open and b.visible and Rect2(at, sz).intersects(b.get_global_rect()))

## space-small-3: on a phone Close keeps its 44 x 44 px for a thumb, but its wood is only as tall as the tabs beside it: a
## square block stood in the header. The boxes are the theme's own, drawn `_slim` px in from the top and the bottom.
func _slim_close() -> void:
	var cut := 0.0
	if _least > 0.0:
		cut = maxf(0.0, floorf((close_btn.get_combined_minimum_size().y - tab_players.get_combined_minimum_size().y) / 2.0))
	var from := panel.get_theme_stylebox(&"normal", &"GameButton")
	if cut == _slim and (cut == 0.0 or from == _slim_of):
		return
	_slim = cut
	_slim_of = from
	for n: StringName in CLOSE_BOXES:
		var had := panel.get_theme_stylebox(n, &"GameButton")
		var b: StyleBox = had.duplicate() if cut > 0.0 else null
		if b is StyleBoxTexture or b is StyleBoxFlat:
			b.expand_margin_top -= cut
			b.expand_margin_bottom -= cut
			close_btn.add_theme_stylebox_override(n, b)
		else:
			close_btn.remove_theme_stylebox_override(n)

## A14: news on the desk moved the rows under the pointer down. Its strip is now taken from the end of the part that can
## give up height (a list, the empty stretch of a form, a phone's page): what stands over it and the buttons under it
## stay where they are.
func _news_slot() -> void:
	if not is_instance_valid(news):
		return
	var at: Node = players_box.get_parent() if not phone.on else phone.scroll.get_parent()
	if not phone.on:
		for b: Control in [form.box, thread_part, civs.form.box, civs.part, letters_box]:
			if b.is_visible_in_tree():
				at = b
				break
	var gives := _gives(at)
	while gives is VBoxContainer:
		at = gives
		gives = _gives(at)
	if news.get_parent() == at and (gives == null or news.get_index() == gives.get_index() + 1):
		return
	news.get_parent().remove_child(news)
	at.add_child(news)
	if gives != null:
		at.move_child(news, gives.get_index() + 1)

## The part of column `at` that takes the height that is left, or null.
static func _gives(at: Node) -> Control:
	for c in at.get_children():
		if c is Control and c.visible and (c.size_flags_vertical & Control.SIZE_EXPAND) != 0:
			return c
	return null

## look-fix: the resource bar's Letters button stuck out half covered behind the desk (which has its own Letters tab).
func _veil_letters() -> void:
	if letters_btn != null and is_instance_valid(letters_btn):
		_veil(letters_btn, _open and letters_btn.visible and Rect2(panel.position, panel.size).intersects(letters_btn.get_global_rect()))

## The STORAGE FULL banner's box, or null.
func _hud_banner() -> Control:
	var n := get_parent()
	while n != null and not ("hud_survival" in n):
		n = n.get_parent()
	var sh = n.get("hud_survival") if n != null else null
	return sh.get("banner") as Control if sh != null and is_instance_valid(sh) else null

## ui-left 4: under a tall clock card the desk starts below the banner's top, so a strip of red with half a line of text
## stuck out over it. While the desk lies on the banner it is not drawn (the resource box says FULL too).
func _veil(b: Control, on: bool) -> void:
	var a := 0.0 if on else 1.0
	if b.modulate.a != a:
		b.modulate.a = a

func _rows() -> void:
	var now: Array = []
	for p in others():
		var info: Dictionary = _infos[p]
		var v := pact(p)
		var line := String(v.get("text", "No pact"))
		var tone := int(v.get("tone", 0))
		if stop_text(p) != "":
			line = "Banned"
		elif _pact_afar(p, v):
			line = line.get_slice(", ", 0)
		elif not LettersView.has_colony(sim, p) and v.is_empty():
			line = "No colony here yet"
			tone = 0
		elif _fallen(p):
			line = "Their colony has fallen"
			tone = 0
		else:
			line = line.get_slice(", ", 0)       # an offer shows as the number beside the name
		now.append([p, _name(p), LettersView.color_of(sim, p, roster_fn.call()), "Online" if bool(info.get("online", false)) else "Offline", line, tone, waiting(p), p == pid])
	if now == _rows_seen or (not _rows_seen.is_empty() and EUI.held(rows_box)):
		return
	_rows_seen = now
	row_builds += 1
	EUI.clear(rows_box)
	rows = {}
	for r in now:
		var b := Button.new()
		b.name = "Player_%d" % int(r[0])
		b.theme_type_variation = &"WorldListItem"
		b.toggle_mode = true
		b.focus_mode = Control.FOCUS_NONE
		b.set_pressed_no_signal(bool(r[7]))
		GameTheme.set_min(b, Vector2(LEFT_ART - 10, 28))
		rows_box.add_child(b)
		b.pressed.connect(select.bind(int(r[0])))
		rows[int(r[0])] = b
		var m := MarginContainer.new()
		m.mouse_filter = Control.MOUSE_FILTER_IGNORE
		m.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		m.add_theme_constant_override(&"margin_left", int(GameTheme.px(8)))      # the list's own mark stands at the left edge
		m.add_theme_constant_override(&"margin_right", int(GameTheme.px(5)))
		for side in [&"margin_top", &"margin_bottom"]:
			m.add_theme_constant_override(side, int(GameTheme.px(2)))
		b.add_child(m)
		var c := EUI.vbox(m, 0)
		c.alignment = BoxContainer.ALIGNMENT_CENTER
		var h := EUI.hbox(c, 3)
		h.add_child(PlayersPanel.swatch(r[2]))
		var nm := EUI.cell(h, String(r[1]), 20)
		nm.name = "Who"
		nm.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		EUI.note(h, String(r[3])).name = "On"
		if int(r[6]) > 0:
			_badge(h, int(r[6]))
		var ln := EUI.cell(c, String(r[4]), 20)
		ln.name = "Line"
		ln.add_theme_color_override(&"font_color", [EUI.MUTED, EUI.GOOD, EUI.BAD][int(r[5])])

func _badge(h: Control, n: int) -> void:
	var pc := PanelContainer.new()
	pc.name = "Badge"
	pc.mouse_filter = Control.MOUSE_FILTER_IGNORE
	pc.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var sb := StyleBoxFlat.new()
	sb.bg_color = EUI.BAD
	sb.border_color = GameTheme.INK
	sb.set_border_width_all(maxi(1, int(GameTheme.px(1))))
	sb.set_corner_radius_all(int(GameTheme.px(3)))
	sb.content_margin_left = GameTheme.px(3)
	sb.content_margin_right = GameTheme.px(3)
	sb.content_margin_top = 0
	sb.content_margin_bottom = 0
	pc.add_theme_stylebox_override(&"panel", sb)
	h.add_child(pc)
	var l := EUI.label(pc, str(n))
	l.name = "N"
	l.add_theme_color_override(&"font_color", GameTheme.PAPER)

## The chosen player's name line, the buttons under the thread, and why one is greyed.
func _head() -> void:
	nobody.visible = pid < 0
	head.visible = pid >= 0
	thread_part.visible = pid >= 0 and not form.is_open()
	if pid < 0:
		return
	var who := _name(pid)
	var v := pact(pid)
	var on := bool(_infos[pid].get("online", false))
	if _pact_rest > 0 and Time.get_ticks_msec() - _pact_rest > PACT_REST_MS:
		_pact_rest = 0
	var no := offer_stop(pid)
	var now := [pid, who, on, v, no, _pact_ask, _pact_rest]
	if now == _head_seen or (not _head_seen.is_empty() and int(_head_seen[0]) == pid and EUI.held(pact_box)):
		return
	if not _head_seen.is_empty() and int(_head_seen[0]) == pid and _head_seen[3].get("buttons") != v.get("buttons"):
		_pact_ask = -1                # what stands between us moved: the press is done
		_pact_rest = 0
		now[5] = -1
		now[6] = 0
	_head_seen = now
	EUI.clear(head)
	head.add_child(PlayersPanel.swatch(LettersView.color_of(sim, pid, roster_fn.call())))
	head_name = EUI.heading(head, who)
	head_name.name = "HeadName"
	EUI.spacer(head)
	head_state = EUI.label(head, String(v.get("text", "")))
	head_state.name = "HeadState"
	head_state.add_theme_color_override(&"font_color", [EUI.MUTED, EUI.GOOD, EUI.BAD][int(v.get("tone", 0))])
	var no_pact := _fallen(pid) and not _pact_afar(pid, v)
	write_btn.disabled = not pid in LettersView.recipients(sim, me)
	offer_btn.disabled = no != ""
	write_btn.visible = LettersView.has_colony(sim, me) and LettersView.has_colony(sim, pid)
	offer_btn.visible = write_btn.visible
	why.text = no
	why.visible = no != ""
	var say := "Your offer waits until %s is back." % who if bool(v.get("wait", false)) else ""
	pact_part.visible = not v.get("buttons", []).is_empty()      # no pact to speak of: the reason has the whole width
	EUI.clear(pact_box)
	for row in v.get("buttons", []):
		var op := String(row[1])
		var kind := int(row[2])
		var b := EUI.button(pact_box, String(row[0]), 17)
		b.name = "Pact_%s_%d" % [op, kind]
		var away := PlayersPanel.pact_away(op, on)
		b.disabled = no_pact or _pact_rest > 0   # (no town needed: soldiers from orbit are enough, Relations.may_deal)
		b.tooltip_text = PlayersPanel._pact_tip(op, kind, who, away)
		if op == "accept" or op == "decline":
			b.text = "%s %s" % [String(row[0]), "alliance" if kind == Rel.PACT_ALLY else "peace"]
		elif op == "break" and _pact_ask == pid:
			b.text = "Break it?"
			say = PlayersPanel.break_does()
		b.pressed.connect(_pact_pressed.bind(op, kind))
		if away and not no_pact and say == "":
			say = PlayersPanel.AWAY_WAITS
	pact_why.text = say
	pact_why.visible = say != ""

## Sent as my command; the buttons rest until the sim has run it. Break asks once more first.
func _pact_pressed(op: String, kind: int) -> void:
	if op == "break" and _pact_ask != pid:
		_pact_ask = pid
	else:
		_pact_ask = -1
		_pact_rest = maxi(1, Time.get_ticks_msec())
		_send(Commands.pact(int(sim.tick), pid, op, Rel.PACT_KINDS[kind]))
	_head.call_deferred()             # not while the pressed button is still sending its signal

## Their town has fallen, and no soldiers from orbit stand between us on any planet: nobody to make a pact with.
func _fallen(p: int) -> bool:
	if not LettersView.player_ok(sim, p):
		return true
	return bool(sim.players[p].defeated) and (sim.relations == null or not sim.relations.men_between(me, p))

func _thread() -> void:
	if pid < 0:
		return
	var now := [pid, _vd, _vl, _vp, _name(pid), stop_text(pid), int(sim.tick) / AGO_TICKS]
	if now == _thread_seen:
		view.live()
		return
	var fresh := _thread_seen.is_empty() or int(_thread_seen[0]) != pid
	if not fresh and view.held():
		view.live()                   # a button is held down: new cards now would lose the click. Asked again in LIVE_S.
		return
	_thread_seen = now
	var bar := thread_sc.get_v_scroll_bar()
	var low := fresh or (_scroll_n > 0 and _scroll_to == 1 << 24) or bar.page <= 0.0 or bar.value + bar.page >= bar.max_value - GameTheme.px(6)
	_scroll_to = 1 << 24 if low else thread_sc.scroll_vertical
	_scroll_n = 3
	var newest := phone.follow(view.list, fresh)       # on a phone the whole page scrolls, not the thread in it
	view.build(sim, me, pid, roster_fn.call(), log_.list if log_ != null else [], stop_text(pid))
	if newest if phone.on else low:
		_read(true)
	else:
		_below = true
		_read_at = -1                    # looked for once the new list has its places (_process)

## What scrolls the thread: its own box, on a phone the whole page.
func _page() -> ScrollContainer:
	return phone.scroll if phone.on else thread_sc

## The letters of the open thread are read: all of them, or as far down as the page has come. One that lies below stays
## unread until the player gets to it.
func _read(all: bool) -> void:
	_below = false
	_read_at = _page().scroll_vertical
	# in the places of the list itself: just after a scroll what is in it still has its old place in the window
	var top := (_page().get_child(0) as Control).global_position.y
	var end := _read_at + _page().size.y + GameTheme.px(6)
	var ids: Array = []
	for id in ThreadView.unread_from(sim, me, pid):
		if _read_asked.has(id):
			continue
		var card: Control = view.card_of(id)
		if not all and card != null and card.get_global_rect().end.y - top > end:
			_below = true
			continue
		_read_asked[id] = true
		ids.append(id)
	if not ids.is_empty():
		_send(Commands.letter_read(int(sim.tick), ids))
