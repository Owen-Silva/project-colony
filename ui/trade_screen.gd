extends CanvasLayer
## Trade screen (lane trade, 2026-12-05). Left: the civilizations you have met (mood and its cause, distance and
## caravan, what they offer and want, coin or barter; a dead one says so). Right: your levers per good ("keep at
## least" with -/+ and back to auto, Sell and Buy) plus Defaults. Bottom: the latest deals, newest first.
## Main creates it once (sets `sim`), opens/closes it and calls refresh(sim) every frame while it is open; the menu
## bar reads menu_unlocked() / menu_hint(). It never writes the sim: every change is a `command` signal
## (Trade.cmd_policy / Trade.cmd_reset) that main enqueues, and the screen shows the new state once the sim has it.
## Cost: built once; refresh compares cached numbers and only sets what changed. Civ cards are rebuilt only when the
## met set changes (filled again when trade.version moves, or each CIV_REFRESH_TICKS for the caravan times), deal
## rows only when a deal lands.
## Layout in art px (640x360 canvas, x3 at 1080p, x2 at 720p): one GamePanel PANEL_W wide, about 330 tall: title
## row; civ cards (scroll) beside the goods table (two columns, 8 + 7 rows of 16); DEAL_ROWS deal rows; footer.
## News (lane worldview): the bottom card has two tabs, Deals and News. News = trade.news (met, caravans on the
## way, swaps, empty trips, a caravan that came home to ruins), newest first, NEWS_ROWS kept, only lines about
## civilizations you have met (visible_news: a caravan of a civ that has not met you yet stays hidden). The
## screen itself is locked until the first contact, so nothing shows before it. Big items (contact, each swap)
## already toast through sim.event (sim/trade.gd); the tab adds no toast of its own.
## Civ news (lane civ-news): the same list also shows what those civilizations are going through (sim.civs.news():
## harvests, famines, growth, decline, broken trade, people moving, collapse), one plain sentence each, newest first.
## Only about civilizations MY colony has met; a civ I have not met that an event names reads "another land". Repeats
## of one kind within GROUP_DAYS are one line (its tooltip lists them) and civ lines take at most half the rows while
## trade has news to fill the rest (news_lines). A line about a civ with a mark on the map opens the map there.
## View only: nothing here is saved, hashed or sent.
## The way (reach-3): each civ's card has By land / By ship / By plane. The marked one is the way the sim uses now
## (Trade.mode_for), a grey one cannot be used and the lines below say why, in the sim's own words (Trade.route_check
## through ui/transport/trade_way.gd). A press sends Trade.cmd_route; the mark moves when the sim has answered.
## Citizens (lane pub-priv-stock, a world with sim.colony.cit): the depot holds public goods and families' goods and
## traders only ever get the public share (sim/trade.gd sells through Colony.withdraw). So Have is the public share, in
## the brass Public colour (game/art/own_marks.gd), the Have head's tooltip says so, and each row's tooltip names the
## families' share. Citizens off: the table is as before.

const NoColony = preload("res://ui/no_colony.gd")   # lane space2: the one line for a player with no colony
const Defs = preload("res://sim/defs.gd")
const Trade = preload("res://sim/trade.gd")
const GameTheme = preload("res://ui/game_theme.gd")
const Inventory = preload("res://ui/inventory.gd")
const SurvivalHud = preload("res://ui/survival_hud.gd")
const Sun = preload("res://sim/sun.gd")
const PixelFont = preload("res://ui/theme/pixel_font.gd")
const GameMenuBar = preload("res://ui/menu_bar.gd")
const UiApi = preload("res://sim/citizens/ui_api.gd")
const OwnMarks = preload("res://game/art/own_marks.gd")
const CivMarks = preload("res://game/civ_marks.gd")   # lane civ-news: the settlements I have found (= the map's marks)
const Player = preload("res://sim/player.gd")
const Contract = preload("res://ui/contract.gd")   # lane mp-ui-s1b: MY colony / trade / hero (player 0 in single player)
const HAVE_PUBLIC_TIP := "Public goods: the government's, what traders can take.\nFamilies' goods are theirs: traders never get them."

const CivWords = preload("res://ui/diplo/civ_words.gd")
const EUI = preload("res://ui/econ/econ_ui.gd")
const EconPhone = preload("res://ui/econ/econ_phone.gd")
const DT = preload("res://sim/transport/defs_transport.gd")
const TradeWay = preload("res://ui/transport/trade_way.gd")      # reach-3: how a civ's traders can come here
const LinesPanel = preload("res://ui/transport/lines_panel.gd")  # reach-3: the times and port names of the boat lines
const NewsRoom = preload("res://ui/news_room.gd")   # phone-hud: room for news on the open page

signal command(cmd: Dictionary)
signal agreements(cid: int)              # civs-c2: "Agreements" on a civ's card (game/main.gd opens the Diplomacy desk there)

const HEADING := Color("#5e3424")       # same brown as the inventory headings
const DIM := Color("#7d5c47")           # secondary text on parchment
const LINK := Color("#a4492a")          # lane civ-news: a news line under the mouse that opens the map
const STEP := 5                          # "keep at least" step per click (Shift: STEP_BIG)
const STEP_BIG := 25
const DEAL_ROWS := 5
const FIT_MARGIN := 4                    # art px kept clear above and below the panel (and above the menu bar)
const PANEL_W := 620                     # art px (the canvas is 640 wide)
const STACK_ART := 420                   # nits-3: a page narrower than this puts the civ cards above the goods
const CIV_ROWS := 6                      # ... text rows its civ cards' list never goes under (it scrolls)
const LEVER_ROWS := 4                    # goods rows the page keeps in sight when it cannot show them all
const ICON := 11                         # icon size in art px (as the inventory's stock rows)
const ROW_H := 11                        # one text line with an icon
const CIV_REFRESH_TICKS := 30            # caravan times in the civ cards move this often (1 s at 1x)
const SPLIT := 8                         # goods 0..SPLIT-1 in the left column, the rest on the right
const MODERN_FROM := 15                  # v0.2.1: Res.SALTPETER..ENGINE (15-21) are hidden until the colony has some
const MODERN_LEFT := 3                   # ... and split 3 left / 4 right under the old two columns (11 + 11 rows at most)
const NEWS_ROWS := 12                    # news lines kept on the tab (the scroll shows DEAL_ROWS of them)
const GROUP_DAYS := 7                    # lane civ-news: one civ's events of one kind this close together are one line
const TIP_EVENTS := 6                    # ... and its tooltip lists at most this many of them
const ELSEWHERE := "another land"        # ... and how a civ I have not met is named
const WAYS := [DT.M_FOOT, DT.M_SHIP, DT.M_PLANE]
const WAY_NAMES := {DT.M_FOOT: "By land", DT.M_SHIP: "By ship", DT.M_PLANE: "By plane"}
const ASK_MS := 3000                     # a pressed way shows as asked this long at most
const SAID_MS := 12000                   # ... and the sim's refusal this long
const NUM_GAP := 0                       # QA V-10: a blank after the Have number (+ one more row separation: 4 art px to the - button)
const LEVER_PAD := 2                     # art px kept clear inside the Your goods frame (right of Buy, under the last row)

var sim                                  # main sets it at creation and on a new world / load
var root: Control
var panel: PanelContainer
var clock_label: Label
var sub: Label                    # what trade is, beside the title (hidden while I have no colony)
var civ_head: Label
var civ_scroll: ScrollContainer
var civ_box: VBoxContainer
var empty_label: Label                   # "not met anyone yet" (tests)
var _empty_card: Control
var deals_box: VBoxContainer
var deals_scroll: ScrollContainer        # the deal rows: DEAL_ROWS tall when the panel fits above the menu bar, else less (scrolls)
var _fit_key := ""
var lever_scroll: ScrollContainer        # v0.2.1: the lever tables: all rows when the panel fits above the menu bar, else less (scrolls)
var _lever_cols: BoxContainer              # the tables inside lever_scroll (its min height = every visible row)
var _lever_card: Control                 # the levers card in the middle row (beside the civ column)
var _civ_col: Control
var no_deals_label: Label
var defaults_button: Button
var civ_cards: Array = []                # one Control per met civ, met_ids() order (tests)
var deal_rows: Array = []                # one Control per shown deal, newest first (tests)
var news_box: VBoxContainer              # the News tab's rows (lane worldview)
var news_rows: Array = []                # one Control per shown news line, newest first (tests)
var no_news_label: Label
var deals_tab: Button
var news_tab: Button
var _news_on := false
var _news_n := -1
var _news_last = null
var _news_met := -1
var _news_civ := [-1, null, -1, -1]      # lane civ-news: the civ news shown: [events, the last one, settlements found, my pid]
var levers: Array = []                   # per good r: {minus, plus, auto, sell, buy (Buttons), keep (Label), have, row}

var _open := false
var _w := {}                             # column widths in art px
var _dip_ver := -2
var _small: Array = []                   # buttons drawn with the compact style
var _flows: Array = []                   # icon rows (HFlowContainer separations follow the scale)
var _check: Texture2D                   # the "on" mark of the Sell / Buy toggles, at the current scale
var _parts: Array = []                   # per civ card: {id, name, tag, mood, where, offers, wants, o, w, orow, wrow}
var _narrow := Vector2.ZERO              # nits-3: the narrow layout in use (page art px, ui scale); x = 0: desktop
var _mid: BoxContainer
var _lever_sep: VSeparator
var _lever_pad: MarginContainer          # round the goods tables: holds the scroll bar's room in the narrow layout
var _sub: Label
var _title_gap: Control
var _esc: Label
var _tabs: Control                       # the row with Recent deals / News
var _keep_heads: Array = []              # the goods tables' heads that stand over buttons, as wide as those
var _tog_heads: Array = []
var _civ_ids: Array = []
var ways := TradeWay.new()               # reach-3: the search for ship routes (one at a time, a little each frame)
var _asked := {}                         # civ id -> {mode, rec, had, seq, until}: pressed, not answered yet
var _way_secs := -1                      # the seconds the cards say the search on now has taken
var _want := {}                          # civ id -> [mode, port]: another harbour picked for the way in use, its way not known yet
var _said := {}                          # civ id -> [text, until]: why the sim refused the last press
var _port_of := {}                       # [civ id, mode] -> the port picked in the list
var _for_sim := 0                        # instance ids the caches belong to
var _for_trade := 0
var _ver := -1
var _civ_tick := -1
var _deal_n := -1
var _deal_last = null
var _c_have := PackedInt32Array()
var _lever_rows: Array = []              # v0.2.1: Good_<r> row per resource (index r), for the modern goods' reveal
var _lever_seen := PackedByteArray()     # v0.2.1: a modern good (SALTPETER..) shows once this colony has had some
var _c_raw := PackedInt32Array()
var _c_keep := PackedInt32Array()
var _c_res := PackedInt32Array()
var _c_sell := PackedInt32Array()
var _c_buy := PackedInt32Array()
var _c_fam := PackedInt32Array()          # lane pub-priv-stock: the families' share shown in each row's tooltip
var _cit_on := false                     # citizens on in the shown sim: Have = the public share, in brass
var _have_heads: Array = []              # the two "Have" column heads

func _init() -> void:
	layer = 11   # above the HUD (10): its Speed/Zoom badge and toasts sat on the full-width panel; Esc closes this before the pause menu
	_measure()
	root = Control.new()
	root.name = "TradeRoot"
	var scaler = GameTheme.apply(root)
	scaler.connect("rescaled", _restyle)
	scaler.connect("rescaled", func(_s):
		_narrow.y = -1.0             # every least size was just set back to its own: a phone's come on again
		_fit())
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
	panel.theme_type_variation = &"GamePanel"
	panel.mouse_filter = Control.MOUSE_FILTER_STOP
	GameTheme.set_min(panel, Vector2(PANEL_W, 0))
	center.add_child(panel)
	var col := VBoxContainer.new()
	GameTheme.set_sep(col, 4)
	panel.add_child(col)
	_build_title(col)
	var mid := BoxContainer.new()          # side by side; one above the other in a phone's width
	GameTheme.set_sep(mid, 6)
	col.add_child(mid)
	_mid = mid
	_build_civ_column(mid)
	_build_levers(mid)
	_build_deals(col)
	_esc = _label(col, "Esc to close", DIM)
	NewsRoom.add(panel, _mid, [_mid])
	_reset_caches()
	root.visible = false
	_restyle(GameTheme.ui_scale)

func _ready() -> void:
	get_viewport().size_changed.connect(_fit)
	_fit()

## Keep the panel on screen above the menu bar at every size: the root stops at the bar's reserve (as
## GameMenuBar.fit_above) and the deal list gets the height the rest of the panel leaves (all DEAL_ROWS when it fits,
## else it scrolls). Cheap when nothing changed (refresh calls it).
func _fit() -> void:
	if root == null or not root.is_inside_tree():
		return
	var vp := root.get_viewport().get_visible_rect().size
	var k := float(GameTheme.scale_for(vp))
	_fit_width(vp)
	var reserve := GameMenuBar.reserve_px(vp)
	var want := (news_box if _news_on else deals_box).get_combined_minimum_size().y
	var lever_want := _lever_cols.get_combined_minimum_size().y
	var lever_cmin := lever_scroll.custom_minimum_size.y
	var mid_min := _mid.get_combined_minimum_size().y
	var chrome := _lever_card.get_combined_minimum_size().y - lever_cmin   # the card without its rows
	var other := panel.get_combined_minimum_size().y - deals_scroll.custom_minimum_size.y - mid_min
	var civ_min := _civ_col.get_combined_minimum_size().y
	var civ_want := 0.0
	if _mid.vertical and civ_scroll.visible:
		civ_want = civ_box.get_combined_minimum_size().y
		civ_min -= civ_scroll.custom_minimum_size.y      # the column without its list, whose height is set below
	var key := "%s|%d|%d|%d|%d|%d|%d" % [vp, int(want), int(lever_want), int(other), int(chrome), int(civ_min), int(civ_want)]
	if key == _fit_key:
		return
	_fit_key = key
	root.offset_bottom = -reserve
	deals_scroll.get_v_scroll_bar().custom_minimum_size.x = Inventory.SCROLLBAR_W * k
	# v0.2.1: 22 goods make the lever tables 11 rows tall: the deals keep at least 2 rows, the levers take what is left
	# (every row when it fits, else at least 4 and they scroll), then the deals take the rest
	var avail := vp.y - reserve - 2.0 * FIT_MARGIN * k - other
	var deals_min := minf(want, 2 * ROW_H * k)
	var room := avail - deals_min - chrome
	var lev_min := minf(lever_want, LEVER_ROWS * ROW_H * k)
	var above := 0.0                                     # the civ cards over the levers
	if _mid.vertical:
		# a phone: the levers keep LEVER_ROWS rows of their taller buttons, the civ cards take what is left, never under
		# CIV_ROWS lines; what the cards do not need goes to the levers
		room -= civ_min + _mid.get_theme_constant(&"separation")
		var civ_least := minf(civ_want, CIV_ROWS * ROW_H * k)
		var row: float = (levers[0].minus as Control).get_combined_minimum_size().y + 2 * k
		lev_min = clampf(room - civ_least, lev_min, maxf(lev_min, minf(lever_want, ROW_H * k + LEVER_ROWS * row)))
		var civ_h := floorf(clampf(room - lev_min, civ_least, civ_want))
		if civ_scroll.visible:
			civ_scroll.custom_minimum_size = Vector2(0, civ_h)
		room -= civ_h
		above = civ_min + _mid.get_theme_constant(&"separation") + civ_h
	var lev := floorf(clampf(room, lev_min, lever_want))
	lever_scroll.custom_minimum_size = Vector2(0, lev)
	var mid_h := above + chrome + lev if _mid.vertical else maxf(civ_min, chrome + lev)
	deals_scroll.custom_minimum_size = Vector2(0, floorf(clampf(avail - mid_h, deals_min, want)))

## nits-3: a window narrower than the page (1024x768 is 512 art px across): the two goods tables go one under the other
## and scroll, the line by the title wraps, and long deals and news take a second line. Wide windows keep the desktop page.
func _fit_width(vp: Vector2) -> void:
	var w := EconPhone.narrow(vp, PANEL_W, FIT_MARGIN)
	var now := Vector2(w, GameTheme.ui_scale if w > 0.0 else 0)
	var thin := w > 0.0
	if now != _narrow:
		if _narrow.x > 0.0:
			EconPhone.restore(deals_box)
			EconPhone.restore(news_box)
			for c: Control in [civ_box, _lever_card, _tabs]:
				EconPhone.restore(c)
		_narrow = now
		GameTheme.set_min(panel, Vector2(w if thin else float(PANEL_W), 0))
		_sub.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART if thin else TextServer.AUTOWRAP_OFF
		_sub.size_flags_horizontal = Control.SIZE_EXPAND_FILL if thin else Control.SIZE_FILL
		_lever_cols.vertical = thin
		_lever_sep.visible = not thin
		# the engine keeps room only for the theme's thin bar: the margin holds the whole one, as in the build dock
		_lever_pad.add_theme_constant_override(&"margin_right", (Inventory.SCROLLBAR_W + 1) * GameTheme.ui_scale if thin else 0)
		lever_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO if thin else ScrollContainer.SCROLL_MODE_SHOW_NEVER
		lever_scroll.get_v_scroll_bar().custom_minimum_size.x = Inventory.SCROLLBAR_W * GameTheme.ui_scale if thin else 0
		_mid.vertical = thin and w < STACK_ART
		GameTheme.set_min(civ_scroll, Vector2.ZERO)      # stacked: _fit gives it its height
		_phone_parts(_mid.vertical)
		_title_gap.visible = not thin or _mid.vertical
		_fit_key = ""
	if not thin:
		return
	var room := w * GameTheme.ui_scale - (Inventory.SCROLLBAR_W + 1) * GameTheme.ui_scale
	for c: Control in [panel, deals_scroll.get_parent().get_parent()]:
		var sb := c.get_theme_stylebox(&"panel")
		room -= sb.get_minimum_size().x if sb != null else 0.0
	EconPhone.settle(deals_box, room)
	EconPhone.settle(news_box, room)

## reach-3: a phone held upright: buttons a thumb can hit, the column heads as wide as those, and neither the line by the
## title nor the one about the Esc key: their room is the civ cards'.
func _phone_parts(on: bool) -> void:
	_sub.visible = not on
	_esc.visible = not on
	var pm := maxi(int(_w.pm), EconPhone.THUMB_ART) if on else int(_w.pm)
	var tog := maxi(int(_w.tog), EconPhone.THUMB_ART) if on else int(_w.tog)
	for h: Control in _keep_heads:
		GameTheme.set_min(h, Vector2(pm * 2 + int(_w.keep) + 4, 0))
	for h: Control in _tog_heads:
		GameTheme.set_min(h, Vector2(tog, 0))
	if on:
		for c: Control in [civ_box, _lever_card, _tabs]:
			EconPhone.thumbs(c)

# --- Public API --------------------------------------------------------------------------------

func open(p_sim = null) -> void:
	if p_sim != null:
		sim = p_sim
	_open = true
	root.visible = true
	refresh(sim)

func close() -> void:
	if not _open:
		return
	_open = false
	root.visible = false

func is_open() -> bool:
	return _open

## The menu bar's Trade slot unlocks at first contact.
func menu_unlocked() -> bool:
	var tr = Contract.trade(sim) if sim != null else null
	return tr != null and tr.any_met()

func menu_hint() -> String:
	return "Meet another civilization to trade"

func refresh(p_sim) -> void:
	if p_sim == null:
		return
	sim = p_sim
	var tr = Contract.trade(p_sim)
	if p_sim.get_instance_id() != _for_sim or (tr != null and tr.get_instance_id() != _for_trade):
		_reset_caches()                  # new world or load: everything is rebuilt from the new sim
		_for_sim = p_sim.get_instance_id()
		_for_trade = tr.get_instance_id() if tr != null else 0
	clock_label.text = SurvivalHud.clock_at(p_sim, Contract.clock_x(p_sim))   # lane sun-l6: local time at my home
	if NoColony.cover(panel.get_child(0) as Container, not Contract.has_colony(p_sim), 1, panel, [sub]):
		return
	if tr == null:
		return
	_sync_levers(p_sim, tr)
	var t := int(p_sim.tick)
	var dv := int(p_sim.diplo.version) if p_sim.get("diplo") != null else -1      # agreements move the prices
	if int(tr.version) != _ver or dv != _dip_ver or t - _civ_tick >= CIV_REFRESH_TICKS or t < _civ_tick:
		var ids: Array = tr.met_ids()
		var wait: bool = ids != _civ_ids and _civ_ids != [null] and EUI.held(civ_box)   # a held button keeps its card
		if ids != _civ_ids and not wait:
			_build_civ_cards(ids)
			_restyle(GameTheme.ui_scale)       # the new "Agreements" buttons
			if _mid.vertical:
				EconPhone.thumbs(civ_box)
		_fill_civ_cards(p_sim)
		_ver = int(tr.version) if not wait else -1      # not forgotten: the next look asks again
		_dip_ver = dv
		_civ_tick = t
	var found: bool = ways.step()
	var hit := _answers(tr)
	hit = _send_wanted(tr) or hit            # before the cards: their questions start the next search
	if ways.checked:                         # the cards' own lines hang on it too: all of it next frame
		ways.checked = false
		_ver = -1
	if hit or found:
		for p in _parts:
			_fill_way(p_sim, p)
	_count_secs()
	var ds: Array = tr.deals
	if ds.size() != _deal_n or tr.met.size() != _news_met or (not ds.is_empty() and not is_same(ds.back(), _deal_last)):
		_build_deal_rows(p_sim)
	var ns: Array = tr.news
	if ns.size() != _news_n or tr.met.size() != _news_met or (not ns.is_empty() and not is_same(ns.back(), _news_last)) \
			or _civ_news_changed(p_sim):
		_build_news_rows(p_sim)
	_fit()

## The Have column: exact up to 5 digits, then "123k" (the column is as wide as "99999").
static func have_text(n: int) -> String:
	return str(n) if n < 100000 else Inventory.short_num(n)

## A keep level: at most 4 characters (9999, then "10k"; the column is as wide as "auto (9999)").
static func keep_text(n: int) -> String:
	return Inventory.short_num(n)

## "Day 3  14:20" for a past tick, from the sim clock now (ticks and the day clock advance together).
static func when_text(p_sim, tick: int) -> String:
	var now := (int(p_sim.day) - 1) * Defs.DAY_TICKS + int(p_sim.day_time)
	var a := maxi(0, now - (int(p_sim.tick) - tick))
	if p_sim.sun_on:                       # lane sun-l6: my home's local time then, like the clock above
		var hx := Contract.clock_x(p_sim)
		return SurvivalHud.clock_text(Sun.local_day(a / Defs.DAY_TICKS + 1, a % Defs.DAY_TICKS, hx), Sun.local_time(a % Defs.DAY_TICKS, hx))
	return SurvivalHud.clock_text(a / Defs.DAY_TICKS + 1, a % Defs.DAY_TICKS)

## "412 tiles away. Caravan on the road (here in ~3m)." from a summary_of() dict.
static func where_text(d: Dictionary) -> String:
	var st := String(d.get("state", ""))
	if st.begins_with("too far"):
		return _cap(st) + "."
	return "%d tiles away. %s." % [int(d.get("dist", 0)), _cap(st)]

## Lane sun-l6, sun on only: " There it is Day 2  14:20." = the civ's local time at its capital ("" with the sun off).
static func there_text(p_sim, cid: int) -> String:
	if not p_sim.sun_on or p_sim.civs == null or not p_sim.civs.civs.has(cid):
		return ""
	return " There it is %s." % SurvivalHud.clock_at(p_sim, int(p_sim.civs.sets[p_sim.civs.civs[cid].capital].x))

## Coin amounts are in mills (1000 = 1 coin): "8.40".
static func coins_text(mills: int) -> String:
	return "%d.%02d" % [mills / 1000, absi(mills % 1000) / 10]

# --- Commands (the only way this screen changes anything) ---------------------------------------

func _on_step(r: int, dir: int) -> void:
	var tr = Contract.trade(sim) if sim != null else null
	if tr == null:
		return
	var k := int(tr.keep_of(Contract.colony(sim), r))
	var n := maxi(0, k + dir * (STEP_BIG if Input.is_key_pressed(KEY_SHIFT) else STEP))
	if n == k and int(tr.keep[r]) >= 0:
		return
	command.emit(Trade.cmd_policy(r, n))

func _on_auto(r: int) -> void:
	command.emit(Trade.cmd_policy(r, -1))

func _on_sell(r: int) -> void:
	var tr = Contract.trade(sim) if sim != null else null
	if tr == null:
		return
	var on := bool(tr.sell[r])
	(levers[r].sell as Button).set_pressed_no_signal(on)    # shows the sim's state; flips when the sim has it
	command.emit(Trade.cmd_policy(r, null, not on))

func _on_buy(r: int) -> void:
	var tr = Contract.trade(sim) if sim != null else null
	if tr == null:
		return
	var on := bool(tr.buy[r])
	(levers[r].buy as Button).set_pressed_no_signal(on)
	command.emit(Trade.cmd_policy(r, null, null, not on))

## By land / By ship / By plane on civ cid's card. The buttons keep showing the sim's state until it answers.
func _on_way(cid: int, mode: int) -> void:
	var tr = Contract.trade(sim) if sim != null else null
	if tr == null or _asked.has(cid):
		return
	_said.erase(cid)
	_want.erase(cid)
	if mode == DT.M_FOOT:
		if tr.routes.has(cid):
			_ask(tr, cid, {"mode": mode}, Trade.cmd_route(cid, DT.M_FOOT))
	else:
		var port := _way_port(tr, cid, mode)
		var w: Dictionary = ways.way(sim, tr, cid, mode, port)
		var cur: Dictionary = tr.routes.get(cid, {})
		var same: bool = not cur.is_empty() and int(cur.port) == port and bool(cur.force) and ways.mode_now(sim, tr, cid) == mode
		if int(w.st) == TradeWay.OK and not same:
			_ask(tr, cid, w.rec, Trade.cmd_route(cid, mode, port, w.rec.pts, true))
		elif w.has("check"):
			_want[cid] = [mode, port, true]      # its way is followed once more first
	_fill_way_of(cid)

## rec = the routes[] record the sim would keep (by land: only its mode); had = the one it holds now.
func _ask(tr, cid: int, rec: Dictionary, cmd: Dictionary) -> void:
	_asked[cid] = {"mode": int(rec.mode), "rec": rec, "had": tr.routes.get(cid), "seq": int(tr.route_seq) + _asked.size(), "until": Time.get_ticks_msec() + ASK_MS}
	command.emit(cmd)

## Lane left-ui: a search can take most of a minute. Its card counts the seconds, so one sees that it goes on ...
func _count_secs() -> void:
	var at: Array = ways._run_for
	var n: int = ways.secs(at[0], at[1]) if not at.is_empty() else -1
	if n == _way_secs:
		return
	_way_secs = n
	if n > 0:
		_fill_way_of(int(at[0]))

## ... and has a button that stops it, or starts a stopped one again.
func _on_way_stop(cid: int) -> void:
	var tr = Contract.trade(sim) if sim != null else null
	if tr == null:
		return
	var port := _way_port(tr, cid, DT.M_SHIP)
	if int(ways.way(sim, tr, cid, DT.M_SHIP, port).st) == TradeWay.OFF:
		ways.resume(cid, port)
	else:
		ways.stop(cid, port)
		if _want.has(cid) and int(_want[cid][0]) == DT.M_SHIP:      # the list goes back to the one in use
			_want.erase(cid)
			_port_of.erase([cid, DT.M_SHIP])
	for p in _parts:                         # another card's search may be the next one
		_fill_way(sim, p)

## A harbour (airport) picked in the list: used when that way is in use (or asked for), as soon as the way to it is
## known; else kept for the next press.
func _on_way_port(i: int, cid: int, mode: int, o: OptionButton) -> void:
	_port_of[[cid, mode]] = o.get_item_id(i)
	ways.resume(cid, o.get_item_id(i))
	_want.erase(cid)
	var tr = Contract.trade(sim) if sim != null else null
	if tr != null and (int(_asked[cid].mode) if _asked.has(cid) else int(tr.routes.get(cid, {}).get("mode", DT.M_FOOT))) == mode:
		_said.erase(cid)
		_want[cid] = [mode, o.get_item_id(i)]
		_send_wanted(tr)
	_fill_way_of(cid)

## Sends every picked change whose way is known now, and forgets the ones that make no sense any more. True = a card
## needs filling again.
func _send_wanted(tr) -> bool:
	var hit := false
	var ids := _want.keys()
	ids.sort()
	for cid: int in ids:
		if _asked.has(cid):
			continue                         # the last press first
		var mode := int(_want[cid][0])
		var port := int(_want[cid][1])
		var cur: Dictionary = tr.routes.get(cid, {})
		var pressed: bool = _want[cid].size() > 2
		if _way_port(tr, cid, mode) != port or (not pressed and (cur.is_empty() or int(cur.mode) != mode or int(cur.port) == port)):
			_want.erase(cid)
			hit = true
			continue
		var w: Dictionary = ways.way(sim, tr, cid, mode, port)
		if int(w.st) == TradeWay.FINDING or bool(w.get("again", false)):
			continue
		_want.erase(cid)
		hit = true
		if int(w.st) == TradeWay.OK:
			if pressed and ways.mode_now(sim, tr, cid) == mode and int(cur.port) == port and bool(cur.force):
				continue                     # in use already
			_ask(tr, cid, w.rec, Trade.cmd_route(cid, mode, port, w.rec.pts, true))
		elif int(w.st) != TradeWay.OFF:      # the list goes back to the one in use (stopped by hand: the card says so)
			_port_of.erase([cid, mode])
			_said[cid] = ["No way to %s: %s." % [LinesPanel.port_label(sim, port), Trade.route_reason_text(int(w.rc), mode)],
				Time.get_ticks_msec() + SAID_MS]
	return hit

## The screen was closed right after a pick: the search goes on, the change is still sent.
func _process(_dt: float) -> void:
	if _open or _want.is_empty() or sim == null:
		return
	var tr = Contract.trade(sim)
	if tr == null or sim.get_instance_id() != _for_sim or tr.get_instance_id() != _for_trade:
		_want = {}                           # another world
		return
	ways.step()
	_answers(tr)                             # an earlier request still out holds the new pick back until it is answered
	_send_wanted(tr)

func _on_defaults() -> void:
	command.emit(Trade.cmd_reset())

# --- Refresh -----------------------------------------------------------------------------------

func _reset_caches() -> void:
	_ver = -1
	_dip_ver = -2
	_lever_seen = PackedByteArray()
	_civ_tick = -1
	_deal_n = -1
	_deal_last = null
	_news_n = -1
	_news_last = null
	_news_met = -1
	_news_civ = [-1, null, -1, -1]
	_civ_ids = [null]                    # never equal to a real id list: the cards are rebuilt
	ways.clear()
	_asked = {}
	_said = {}
	_want = {}
	_port_of = {}
	_c_have = _blank()                   # (packed arrays are values: each one is replaced, not resized in a loop)
	_c_raw = _blank()
	_c_keep = _blank()
	_c_res = _blank()
	_c_sell = _blank()
	_c_buy = _blank()
	_c_fam = _blank()

## Lane pub-priv-stock: citizens on / off changed: the Have numbers turn brass (public) or back, the Have heads get
## or lose their tooltip, and every row is set again.
func _set_cit(on: bool) -> void:
	_cit_on = on
	for hd in _have_heads:
		(hd as Label).tooltip_text = HAVE_PUBLIC_TIP if on else ""
		(hd as Label).mouse_filter = Control.MOUSE_FILTER_PASS if on else Control.MOUSE_FILTER_IGNORE
	for L in levers:
		var hl: Label = (L as Dictionary).have
		if on:
			hl.add_theme_color_override(&"font_color", OwnMarks.PUBLIC_TEXT)
		else:
			hl.remove_theme_color_override(&"font_color")
	_c_have = _blank()

static func _blank() -> PackedInt32Array:
	var a := PackedInt32Array()
	a.resize(Defs.RES_COUNT)
	a.fill(-99)
	return a

func _sync_levers(s, tr) -> void:
	var c = Contract.colony(s)
	var custom := false
	var cit = c.cit if c != null else null   # MY colony's citizens (UiApi.cit reads player 0)
	if (cit != null) != _cit_on:
		_set_cit(cit != null)
	if _lever_seen.size() != Defs.RES_COUNT:
		_lever_seen.resize(Defs.RES_COUNT)
		_lever_seen.fill(0)
	for r in Defs.RES_COUNT:
		var total := int(c.stock[r])
		if r >= MODERN_FROM and _lever_seen[r] == 0 and Trade.TIER[r] != Trade.NOT_TRADED and (total > 0 or int(tr.keep[r]) >= 0):
			_lever_seen[r] = 1
			if r < _lever_rows.size() and _lever_rows[r] != null:
				(_lever_rows[r] as Control).visible = true
		var have := total                # with citizens: the public share (traders never get families' goods)
		if cit != null:
			have = clampi(int(cit.public_stock(r)), 0, total)
		var fam := total - have
		var raw := int(tr.keep[r])
		var k := int(tr.keep_of(c, r))
		var res := int(c.stock_reserved[r])
		var se := int(bool(tr.sell[r]))
		var bu := int(bool(tr.buy[r]))
		if raw >= 0 or bool(se) != Trade.default_sell(r) or bu == 0:   # food is not for sale by default
			custom = true
		if have == _c_have[r] and raw == _c_raw[r] and k == _c_keep[r] and res == _c_res[r] and se == _c_sell[r] and bu == _c_buy[r] and fam == _c_fam[r]:
			continue
		_c_have[r] = have
		_c_fam[r] = fam
		_c_raw[r] = raw
		_c_keep[r] = k
		_c_res[r] = res
		_c_sell[r] = se
		_c_buy[r] = bu
		var L: Dictionary = levers[r]
		var hl: Label = L.have
		hl.text = have_text(have)
		hl.modulate.a = 0.55 if have == 0 else 1.0
		var kl: Label = L.keep
		if raw < 0:
			kl.text = "auto (%s)" % keep_text(k)
			kl.add_theme_color_override(&"font_color", DIM)
		else:
			kl.text = keep_text(raw)
			kl.add_theme_color_override(&"font_color", HEADING)
		(L.auto as Button).visible = raw >= 0
		(L.minus as Button).disabled = k <= 0
		_set_toggle(L.sell, se == 1)
		_set_toggle(L.buy, bu == 1)
		var spare := maxi(0, mini(total - res - k, have))    # as the sim: above keep, unreserved, public only
		var lack := maxi(0, k - total)                       # as the sim (Trade.lack): families' goods count here
		var tip := "%s: you have %d. Keep at least %d%s." % [_res_name(r), have, k, " (auto)" if raw < 0 else ""]
		if cit != null:
			tip = "%s: you have %d public. Keep at least %d%s." % [_res_name(r), have, k, " (auto)" if raw < 0 else ""]
			if fam > 0:
				tip += "\nFamilies hold %d more: theirs, traders never get them." % fam
		if se == 1:
			tip += "\nSell yes: traders may take what is above %d (%d now)." % [k, spare]
		else:
			tip += "\nSell no: traders never take it."
		if bu == 1 and cit != null:
			tip += "\nBuy yes: traders may bring it while the depot holds less than %d, families' goods too (%d short now)." % [k, lack]
		elif bu == 1:
			tip += "\nBuy yes: traders may bring it while you have less than %d (%d short now)." % [k, lack]
		else:
			tip += "\nBuy no: traders never bring it."
		(L.row as Control).tooltip_text = tip
	defaults_button.disabled = not custom

func _set_toggle(b: Button, on: bool) -> void:
	b.set_pressed_no_signal(on)
	b.icon = _check if on else null

func _build_civ_cards(ids: Array) -> void:
	for c in civ_cards:
		civ_box.remove_child(c)
		c.queue_free()
	civ_cards.clear()
	for p in _parts:
		_small.erase(p.deal)
		for m in WAYS:
			_small.erase(p.ways[m])
		_small.erase(p.stop)
	_parts.clear()
	_civ_ids = ids.duplicate()
	for cid in ids:
		var card := PanelContainer.new()
		card.theme_type_variation = &"ResourceBar"
		card.name = "Civ_%d" % int(cid)
		civ_box.add_child(card)
		var v := VBoxContainer.new()
		GameTheme.set_sep(v, 1)
		card.add_child(v)
		var top := HBoxContainer.new()
		GameTheme.set_sep(top, 4)
		v.add_child(top)
		var nm := _label(top, "", HEADING)
		nm.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		nm.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART      # a long name takes a second line, never cut
		var tag := _label(top, "", DIM)
		tag.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
		var mood := _wrap(v, "")
		var where := _wrap(v, "", DIM)
		var way := _build_way(v, int(cid))
		var prices := _wrap(v, "")
		prices.name = "Prices"
		var o := _icon_line(v, "Offers")
		var w := _icon_line(v, "Wants")
		var deal := _small_button(v, "Agreements", Vector2.ZERO)
		deal.name = "Agreements"
		deal.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
		deal.pressed.connect(func(): agreements.emit(int(cid)))
		civ_cards.append(card)
		var part := {"id": int(cid), "name": nm, "tag": tag, "mood": mood, "where": where, "prices": prices, "deal": deal,
			"offers": o[1], "wants": w[1], "orow": o[0], "wrow": w[0], "o": null, "w": null}
		part.merge(way)
		_parts.append(part)
	var n := ids.size()
	civ_head.text = "Civilizations met (%d)" % n if n > 0 else "Civilizations"
	empty_label.visible = n == 0
	_empty_card.visible = n == 0
	civ_scroll.visible = n > 0

func _fill_civ_cards(s) -> void:
	var tr = Contract.trade(s)
	for p in _parts:
		var m := ways.mode_now(s, tr, int(p.id))
		if m == TradeWay.UNKNOWN:            # what it said last, else the way as it was chosen
			m = int(p.get("mode", int(tr.routes[int(p.id)].mode)))
		p.mode = m
		var d: Dictionary = tr.summary_of(s, int(p.id), m)
		var alive := bool(d.get("alive", true))
		(p.name as Label).text = String(d.get("name", ""))
		(p.tag as Label).text = ("coin" if bool(d.get("coin", false)) else "barter") if alive else "gone"
		var cause := Contract.hide_unmet(s, String(d.get("cause", "")))   # "buying grain from <a civ I may not know>"
		if alive:
			(p.mood as Label).text = cause if cause != "" else _cap(String(d.get("mood", "")))
			(p.where as Label).text = where_text(d) + there_text(s, int(p.id))
		else:
			(p.mood as Label).text = "Gone: nobody is left to trade with."
			(p.where as Label).text = cause
		var pr: Array = CivWords.price_line(s, Contract.me(s), int(p.id))
		(p.prices as Label).text = String(pr[0])
		(p.prices as Label).visible = pr[0] != ""
		(p.prices as Label).add_theme_color_override(&"font_color", [DIM, EUI.GOOD, EUI.BAD][int(pr[1])])
		(p.orow as Control).visible = alive
		(p.wrow as Control).visible = alive
		if alive:
			_set_icons(p, "o", p.offers, d.get("offers", []), "nothing")
			_set_icons(p, "w", p.wants, d.get("wants", []), "nothing")
		_fill_way(s, p)

# --- By land / By ship / By plane (reach-3) ----------------------------------------------------

func _build_way(v: Control, cid: int) -> Dictionary:
	var f := HFlowContainer.new()
	f.name = "Ways"
	v.add_child(f)
	_flows = _flows.filter(func(x): return is_instance_valid(x))
	_flows.append(f)
	_flow_sep(f)
	var bs := {}
	for m in WAYS:
		var b := _small_button(f, WAY_NAMES[m], Vector2.ZERO)
		b.name = ["Land", "", "Ship", "Plane"][m]
		b.toggle_mode = true
		b.pressed.connect(_on_way.bind(cid, m))
		bs[m] = b
	var picks := {}
	for m in [DT.M_SHIP, DT.M_PLANE]:
		var o := OptionButton.new()
		o.name = "ShipPort" if m == DT.M_SHIP else "PlanePort"
		o.focus_mode = Control.FOCUS_NONE
		o.clip_text = true
		o.fit_to_longest_item = false
		o.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		o.visible = false
		GameTheme.set_font(o, 1)
		o.item_selected.connect(_on_way_port.bind(cid, m, o))
		v.add_child(o)
		picks[m] = o
	var times := _wrap(v, "", DIM)
	times.name = "WayTimes"
	var note := _wrap(v, "", DIM)
	note.name = "WayNote"
	var stop := _small_button(v, "Stop looking", Vector2.ZERO)
	stop.name = "WayStop"
	stop.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	stop.visible = false
	stop.pressed.connect(_on_way_stop.bind(cid))
	return {"ways": bs, "wrow_ways": f, "ports": picks, "port_ids": {}, "times": times, "note": note, "stop": stop}

## The port a way uses: the one picked, else the one the route in use has, else the nearest. 0 = I have none.
func _way_port(tr, cid: int, mode: int) -> int:
	var ids: Array = TradeWay.ports(sim, tr, mode).map(func(x): return x[1])
	var want := int(_port_of.get([cid, mode], 0))
	if ids.has(want):
		return want
	var cur: Dictionary = tr.routes.get(cid, {})
	if not cur.is_empty() and int(cur.mode) == mode and ids.has(int(cur.port)):
		return int(cur.port)
	return int(ids[0]) if not ids.is_empty() else 0

## Did the sim answer a press, or is an answer (or a refusal's text) over? True = the cards need filling again.
func _answers(tr) -> bool:
	var now := Time.get_ticks_msec()
	var hit := false
	var alone := _asked.size() == 1
	for cid in _asked.keys():
		var a: Dictionary = _asked[cid]
		if int(tr.route_seq) > int(a.seq):
			if not _taken(tr, cid, a):
				_said[cid] = ["%s: %s." % [WAY_NAMES[int(a.mode)], _why_not(tr, cid, a, alone)], now + SAID_MS]
		elif now < int(a.until):
			continue
		_asked.erase(cid)
		hit = true
	for cid in _said.keys():
		if now >= int(_said[cid][1]):
			_said.erase(cid)
			hit = true
	return hit

## Did the sim do what was asked for this civ? A route it takes is always a new record. (tr.last_reason is only the
## last answer of all: with two civs asked at once it can belong to the other one.)
func _taken(tr, cid: int, a: Dictionary) -> bool:
	if int(a.mode) == DT.M_FOOT:
		return not tr.routes.has(cid)
	return tr.routes.has(cid) and not is_same(tr.routes[cid], a.had)

func _why_not(tr, cid: int, a: Dictionary, alone: bool) -> String:
	var rc := int(tr.last_reason) if alone else 0
	if rc == 0 and int(a.mode) != DT.M_FOOT:
		rc = maxi(0, ways.check(sim, tr, cid, a.rec))
	return Trade.route_reason_text(rc, int(a.mode)) if rc != 0 else "that did not work, try again"

func _fill_way_of(cid: int) -> void:
	for p in _parts:
		if int(p.id) == cid:
			_fill_way(sim, p)

func _fill_way(s, p: Dictionary) -> void:
	var tr = Contract.trade(s)
	var cid := int(p.id)
	var c = s.civs.life.civ.get(cid) if s.civs != null and s.civs.life != null else null
	var alive: bool = c != null and bool(c.alive)
	for k in ["wrow_ways", "times", "note"]:
		(p[k] as Control).visible = alive
	if not alive:
		(p.stop as Button).visible = false
		for m in p.ports:
			(p.ports[m] as Control).visible = false
		return
	var now := ways.mode_now(s, tr, cid)
	if now == TradeWay.UNKNOWN or ways.way(s, tr, cid, DT.M_SHIP, _way_port(tr, cid, DT.M_SHIP)).has("check"):
		if not p.has("full"):                # else the card stays as it is for these few frames
			for m in WAYS:
				(p.ways[m] as Button).disabled = true
				_set_toggle(p.ways[m], false)
			(p.times as Label).visible = false
			(p.stop as Button).visible = false
			(p.note as Label).text = "Checking the ways here..."
		return
	p.full = true
	var ask: Dictionary = _asked.get(cid, {})
	var times: Array = []
	var notes: Array = []
	var why := {}                        # mode -> why it cannot be used
	var stop := ""                       # what the button under the lines does
	for m in WAYS:
		var eta := 1 << 30
		var finding := false
		if m == DT.M_FOOT:
			if tr.land_ok(cid):
				eta = tr.eta_of(s, cid, m)
			else:
				why[m] = tr.far_text(cid)
		else:
			_fill_ports(s, tr, p, m)
			var w: Dictionary = ways.way(s, tr, cid, m, _way_port(tr, cid, m))
			finding = int(w.st) == TradeWay.FINDING
			if int(w.st) == TradeWay.OK:
				eta = tr.route_eta(s, cid, w.rec)
			elif int(w.st) == TradeWay.OFF:
				why[m] = "you stopped the search"
				stop = "Look again"
			elif not finding:
				why[m] = Trade.route_reason_text(int(w.rc), m)
		var b: Button = p.ways[m]
		b.disabled = eta == 1 << 30 or not ask.is_empty()
		_set_toggle(b, now == m)
		b.tooltip_text = "%s: %s." % [WAY_NAMES[m], why[m]] if why.has(m) else ""
		if eta != 1 << 30:
			times.append("%s %s" % [String(WAY_NAMES[m]).to_lower(), LinesPanel.eta_text(eta)])
		if finding:
			stop = "Stop looking"
			var n: int = ways.secs(cid, _way_port(tr, cid, m))
			notes.append(("Looking for a way by ship..." if not _want.has(cid) else
				"Looking for a way to %s..." % LinesPanel.port_label(s, int(_want[cid][1])))
				+ (" %d s so far" % n if n > 0 else (" Another search goes first." if n < 0 else "")))
	var cur: Dictionary = tr.routes.get(cid, {})
	if not cur.is_empty():
		var rc := ways.check(s, tr, cid, cur)
		if rc != 0:
			var how: String = WAY_NAMES[int(cur.mode)]
			notes.push_front("%s does not work now: %s. %s" % [how, Trade.route_reason_text(rc, int(cur.mode)),
				"They come by land." if tr.land_ok(cid) else "Nobody can come."])
			if String(why.get(int(cur.mode), "")) == Trade.route_reason_text(rc, int(cur.mode)):
				why.erase(int(cur.mode))
	for m in WAYS:
		if why.has(m):
			notes.append("%s: %s." % [WAY_NAMES[m], why[m]])
	if not ask.is_empty():
		notes.push_front("Asking for trade %s..." % String(WAY_NAMES[int(ask.mode)]).to_lower())
	elif _said.has(cid) and not notes.has(_said[cid][0]):
		notes.push_front(_said[cid][0])
	(p.times as Label).text = "One way: %s." % ", ".join(times)
	(p.times as Label).visible = not times.is_empty()
	(p.note as Label).text = "\n".join(notes)
	(p.note as Label).visible = not notes.is_empty()
	(p.stop as Button).visible = stop != ""
	if stop != "":
		(p.stop as Button).text = stop

## The list of my harbours (airports), nearest first; only shown when there is a choice.
func _fill_ports(s, tr, p: Dictionary, mode: int) -> void:
	var o: OptionButton = p.ports[mode]
	var list: Array = TradeWay.ports(s, tr, mode)
	o.visible = list.size() > 1
	if p.port_ids.get(mode) != list:
		p.port_ids[mode] = list
		o.clear()
		for x in list:
			o.add_item("%s (%d tiles away)" % [LinesPanel.port_label(s, int(x[1])), int(x[0])], int(x[1]))
	var i := o.get_item_index(_way_port(tr, int(p.id), mode))
	if i >= 0 and i != o.selected:
		o.select(i)

## Icons for `list` (resource indices) in `flow`, rebuilt only when the list changed.
func _set_icons(p: Dictionary, key: String, flow: Control, list: Array, none: String) -> void:
	if p[key] != null and p[key] == list:
		return
	p[key] = list.duplicate()
	for ch in flow.get_children():
		flow.remove_child(ch)
		ch.queue_free()
	if list.is_empty():
		_label(flow, none, DIM)
		return
	for r in list:
		_icon(flow, int(r))

func _build_deal_rows(s) -> void:
	for row in deal_rows:
		deals_box.remove_child(row)
		row.queue_free()
	deal_rows.clear()
	var ds: Array = Contract.trade(s).deals
	_deal_n = ds.size()
	_deal_last = ds.back() if not ds.is_empty() else null
	for i in mini(DEAL_ROWS, ds.size()):
		deal_rows.append(_deal_row(s, ds[ds.size() - 1 - i]))
	no_deals_label.visible = deal_rows.is_empty()

func _deal_row(s, d: Dictionary) -> Control:
	var h := HBoxContainer.new()
	GameTheme.set_sep(h, 3)
	GameTheme.set_min(h, Vector2(0, ROW_H))
	h.clip_contents = true
	h.mouse_filter = Control.MOUSE_FILTER_PASS
	deals_box.add_child(h)
	var who := Contract.civ_title(s, int(d.get("civ", -1)))
	h.tooltip_text = "%s: %s" % [who, Defs.one_words(Trade.deal_text(d))]
	var when := _label(h, when_text(s, int(d.get("tick", 0))), DIM)
	GameTheme.set_min(when, Vector2(_w.when, 0))
	var nm := _label(h, who, HEADING)
	nm.clip_text = true
	GameTheme.set_min(nm, Vector2(_w.who, 0))
	var got: Dictionary = d.get("got", {})
	var gave: Dictionary = d.get("gave", {})
	var names := got.size() + gave.size() <= 4
	if String(d.get("how", "barter")) == "coin":
		if not gave.is_empty():
			_label(h, "sold", DIM)
			_chips(h, gave, names)
			_label(h, "for %s coins" % coins_text(int(d.get("coin_in", 0))), DIM)
		if not got.is_empty():
			_label(h, "  bought" if not gave.is_empty() else "bought", DIM)
			_chips(h, got, names)
			_label(h, "for %s coins" % coins_text(int(d.get("coin_out", 0))), DIM)
	else:
		if not gave.is_empty():
			_label(h, "gave", DIM)
			_chips(h, gave, names)
		if not got.is_empty():
			_label(h, "  got" if not gave.is_empty() else "got", DIM)
			_chips(h, got, names)
	return h

func _chips(parent: Control, m: Dictionary, names: bool) -> void:
	var keys: Array = []
	for k in m:
		keys.append(int(k))
	keys.sort()
	for r in keys:
		var n := int(m[r] if m.has(r) else m.get(str(r), 0))
		var c := HBoxContainer.new()
		GameTheme.set_sep(c, 1)
		c.mouse_filter = Control.MOUSE_FILTER_PASS
		c.tooltip_text = Contract.amount(n, r) if r >= 0 and r < Defs.RES_COUNT else str(n)
		parent.add_child(c)
		_icon(c, r)
		_label(c, ("%d %s" % [n, _res_name(r)]) if names else str(n))

# --- Building ----------------------------------------------------------------------------------

func _measure() -> void:
	var nm := 0
	for r in Defs.RES_COUNT:
		if Trade.TIER[r] == Trade.NOT_TRADED:
			continue                     # v0.2.4 LV-B: the level goods never show here until LV-C trades them
		nm = maxi(nm, PixelFont.text_width(_res_name(r)))
	_w["name"] = nm + 2
	# QA V-10: fixed columns wide enough for every number the table shows (have_text / keep_text cap them), so 5-digit
	# stock (the sandbox) no longer widens its row and the columns stay straight
	_w["have"] = PixelFont.text_width("99999") + 3
	_w["pm"] = 12
	_w["auto"] = PixelFont.text_width("auto") + 4
	_w["keep"] = maxi(PixelFont.text_width("auto (9999)"), PixelFont.text_width("9999") + 2 + int(_w.auto)) + 1
	_w["tog"] = PixelFont.text_width("Sell") + 3
	_w["when"] = PixelFont.text_width("Day 99  23:59") + 2
	_w["who"] = 70
	_w["label"] = PixelFont.text_width("Offers") + 3

func _build_title(col: Control) -> void:
	var top := HBoxContainer.new()
	GameTheme.set_sep(top, 8)
	col.add_child(top)
	var title := Label.new()
	title.text = "Trade"
	title.theme_type_variation = &"PanelTitle"
	GameTheme.set_font(title, 2)
	top.add_child(title)
	sub = _label(top, "Civilizations you have met trade by land, ship or plane. You set the rules.", DIM)
	sub.size_flags_vertical = Control.SIZE_SHRINK_END
	_sub = sub
	_title_gap = Control.new()
	_title_gap.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	top.add_child(_title_gap)
	clock_label = _label(top, "", HEADING)
	clock_label.size_flags_vertical = Control.SIZE_SHRINK_END

func _build_civ_column(mid: Control) -> void:
	var left := VBoxContainer.new()
	GameTheme.set_sep(left, 2)
	left.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	GameTheme.set_min(left, Vector2(120, 0))
	mid.add_child(left)
	_civ_col = left
	civ_head = _label(left, "Civilizations", HEADING)
	civ_scroll = ScrollContainer.new()
	civ_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	civ_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	left.add_child(civ_scroll)
	civ_box = VBoxContainer.new()
	GameTheme.set_sep(civ_box, 3)
	civ_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	civ_scroll.add_child(civ_box)
	_empty_card = PanelContainer.new()
	_empty_card.theme_type_variation = &"ResourceBar"
	left.add_child(_empty_card)
	empty_label = _wrap(_empty_card, "You have not met another civilization yet. Explore, or wait for a caravan to find you.")
	civ_scroll.visible = false

func _build_levers(mid: Control) -> void:
	var card := PanelContainer.new()
	card.theme_type_variation = &"ResourceBar"
	mid.add_child(card)
	var v := VBoxContainer.new()
	GameTheme.set_sep(v, 2)
	card.add_child(v)
	var head := HBoxContainer.new()
	GameTheme.set_sep(head, 4)
	v.add_child(head)
	_label(head, "Your goods", HEADING)
	var gap := Control.new()
	gap.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(gap)
	defaults_button = _small_button(head, "Defaults", Vector2(0, 0))
	defaults_button.tooltip_text = "Every good back to auto, Sell yes and Buy yes."
	defaults_button.pressed.connect(_on_defaults)
	var hint := _wrap(v, "Traders bring goods you have less of than you keep, and take only the extra.", DIM)
	hint.tooltip_text = "Goods promised to haulers are never traded. What arrives must fit in your storage."
	hint.mouse_filter = Control.MOUSE_FILTER_PASS
	lever_scroll = ScrollContainer.new()   # v0.2.1: scrolls only when the 22 goods' rows don't fit (see _fit)
	lever_scroll.name = "LeverScroll"
	lever_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	lever_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_SHOW_NEVER   # wheel scrolls; no bar eats the Buy column
	v.add_child(lever_scroll)
	var cols := BoxContainer.new()
	GameTheme.set_sep(cols, 0)
	cols.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_lever_pad = MarginContainer.new()
	_lever_pad.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	lever_scroll.add_child(_lever_pad)
	_lever_pad.add_child(cols)
	_lever_cols = cols
	_lever_card = card
	var a := _lever_table(cols)
	_lever_sep = VSeparator.new()
	cols.add_child(_lever_sep)
	var b := _lever_table(cols)
	_gap(cols, LEVER_PAD)          # QA sb2560 07: the Buy column sat on the card's right frame
	for r in Defs.RES_COUNT:
		_lever_row(a if _left_col(r) else b, r)
	var foot := Control.new()      # ... and the last row (Wool) on its bottom frame
	foot.mouse_filter = Control.MOUSE_FILTER_IGNORE
	GameTheme.set_min(foot, Vector2(0, LEVER_PAD))
	v.add_child(foot)

func _lever_table(parent: Control) -> VBoxContainer:
	var t := VBoxContainer.new()
	GameTheme.set_sep(t, 2)
	parent.add_child(t)
	var h := HBoxContainer.new()
	GameTheme.set_sep(h, 2)
	t.add_child(h)
	var good := _label(h, "Good", DIM)
	GameTheme.set_min(good, Vector2(ICON + 2 + int(_w.name), 0))
	var have := _label(h, "Have", DIM)
	have.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	GameTheme.set_min(have, Vector2(_w.have, 0))
	_have_heads.append(have)
	_gap(h, NUM_GAP)
	var keep := _label(h, "Keep at least", DIM)
	keep.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	GameTheme.set_min(keep, Vector2(int(_w.pm) * 2 + int(_w.keep) + 4, 0))
	keep.mouse_filter = Control.MOUSE_FILTER_PASS
	keep.tooltip_text = "Traders bring a good only while you have less than this,\nand take only what is above it. Shift-click -/+ for steps of %d." % STEP_BIG
	var sell := _label(h, "Sell", DIM)
	sell.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_keep_heads.append(keep)
	GameTheme.set_min(sell, Vector2(_w.tog, 0))
	sell.mouse_filter = Control.MOUSE_FILTER_PASS
	sell.tooltip_text = "May traders take this good when you have more than you keep?"
	var buy := _label(h, "Buy", DIM)
	buy.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	GameTheme.set_min(buy, Vector2(_w.tog, 0))
	buy.mouse_filter = Control.MOUSE_FILTER_PASS
	buy.tooltip_text = "May traders bring this good when you have less than you keep?"
	_tog_heads.append_array([sell, buy])
	return t

## Which lever column good `r` sits in: 0..SPLIT-1 left, SPLIT..14 right, then the modern goods 3 left / 4 right.
static func _left_col(r: int) -> bool:
	return r < SPLIT or (r >= MODERN_FROM and r < MODERN_FROM + MODERN_LEFT)

func _lever_row(parent: Control, r: int) -> void:
	var h := HBoxContainer.new()
	GameTheme.set_sep(h, 2)
	h.mouse_filter = Control.MOUSE_FILTER_PASS
	h.name = "Good_%d" % r
	parent.add_child(h)
	if _lever_rows.size() <= r:
		_lever_rows.resize(r + 1)
	_lever_rows[r] = h
	h.visible = r < MODERN_FROM          # the modern goods wait for _sync_levers to see some
	_icon(h, r).mouse_filter = Control.MOUSE_FILTER_IGNORE
	var nm := _label(h, _res_name(r))
	GameTheme.set_min(nm, Vector2(_w.name, 0))
	var have := _label(h, "0")
	have.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	GameTheme.set_min(have, Vector2(_w.have, 0))
	_gap(h, NUM_GAP)
	var minus := _small_button(h, "-", Vector2(_w.pm, 0))
	minus.pressed.connect(_on_step.bind(r, -1))
	var cell := HBoxContainer.new()
	GameTheme.set_sep(cell, 2)
	GameTheme.set_min(cell, Vector2(_w.keep, 0))
	h.add_child(cell)
	var keep := _label(cell, "")
	keep.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	keep.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	var auto := _small_button(cell, "auto", Vector2(_w.auto, 0))
	auto.tooltip_text = "Back to auto: the game picks the level."
	auto.visible = false
	auto.pressed.connect(_on_auto.bind(r))
	var plus := _small_button(h, "+", Vector2(_w.pm, 0))
	plus.pressed.connect(_on_step.bind(r, 1))
	var sell := _toggle(h)
	sell.tooltip_text = "Sell %s: traders may take what is above your keep level." % _res_name(r).to_lower()
	sell.pressed.connect(_on_sell.bind(r))
	var buy := _toggle(h)
	buy.tooltip_text = "Buy %s: traders may bring it while you have less than your keep level." % _res_name(r).to_lower()
	buy.pressed.connect(_on_buy.bind(r))
	levers.append({"minus": minus, "plus": plus, "auto": auto, "sell": sell, "buy": buy, "keep": keep, "have": have, "row": h})

## A fixed blank `art` px wide in a table row (the row's separation still applies on both sides).
func _gap(parent: Control, art: int) -> void:
	var g := Control.new()
	g.mouse_filter = Control.MOUSE_FILTER_IGNORE
	GameTheme.set_min(g, Vector2(art, 0))
	parent.add_child(g)

func _build_deals(col: Control) -> void:
	var card := PanelContainer.new()
	card.theme_type_variation = &"ResourceBar"
	col.add_child(card)
	var v := VBoxContainer.new()
	GameTheme.set_sep(v, 2)
	card.add_child(v)
	var tabs := HBoxContainer.new()
	GameTheme.set_sep(tabs, 2)
	v.add_child(tabs)
	_tabs = tabs
	deals_tab = _small_button(tabs, "Recent deals", Vector2.ZERO)
	news_tab = _small_button(tabs, "News", Vector2.ZERO)
	var grp := ButtonGroup.new()
	for b in [deals_tab, news_tab]:
		b.toggle_mode = true
		b.button_group = grp
	deals_tab.set_pressed_no_signal(true)
	deals_tab.tooltip_text = "Your latest swaps"
	news_tab.tooltip_text = "The civilizations you have met: their caravans and swaps,\nharvests, famines, growth and falls"
	deals_tab.pressed.connect(func(): show_news(false))
	news_tab.pressed.connect(func(): show_news(true))
	deals_scroll = ScrollContainer.new()
	deals_scroll.name = "DealsScroll"
	deals_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	deals_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	v.add_child(deals_scroll)
	deals_box = VBoxContainer.new()
	deals_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	GameTheme.set_sep(deals_box, 1)
	GameTheme.set_min(deals_box, Vector2(0, DEAL_ROWS * ROW_H + DEAL_ROWS - 1))
	deals_scroll.add_child(deals_box)
	no_deals_label = _label(deals_box, "No deals yet. Each civilization in reach checks once a day for a swap worth the trip.", DIM)
	news_box = VBoxContainer.new()
	news_box.name = "NewsBox"
	news_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	news_box.visible = false
	GameTheme.set_sep(news_box, 1)
	GameTheme.set_min(news_box, Vector2(0, DEAL_ROWS * ROW_H + DEAL_ROWS - 1))
	deals_scroll.add_child(news_box)
	no_news_label = _label(news_box, "No news yet.", DIM)

## Bottom card: the News tab (true) or Recent deals (false).
func show_news(on: bool) -> void:
	_news_on = on
	news_box.visible = on
	deals_box.visible = not on
	news_tab.set_pressed_no_signal(on)
	deals_tab.set_pressed_no_signal(not on)
	deals_scroll.scroll_vertical = 0
	_fit_key = ""
	_fit()

func news_shown() -> bool:
	return _news_on

## trade.news lines the player may see, newest first, at most n: only about civilizations already met
## (an unmet civ's caravan on its way to you is news only after contact).
static func visible_news(tr, n: int = NEWS_ROWS) -> Array:
	var out: Array = []
	if tr == null:
		return out
	var ns: Array = tr.news
	for i in range(ns.size() - 1, -1, -1):
		var e: Dictionary = ns[i]
		if tr.is_met(int(e.get("civ", -1))):
			out.append(e)
			if out.size() >= n:
				break
	return out

## The News tab's lines, newest first, at most n: trade news and civ news together, [{tick, civ, text, tip}]. Civ
## lines take at most half of them while trade news can fill the other half.
static func news_lines(s, n: int = NEWS_ROWS) -> Array:
	var tr = Contract.trade(s) if s != null else null
	var trade := visible_news(tr, n)
	var life := civ_lines(s, tr).slice(0, maxi(n / 2, n - trade.size()))
	var out: Array = []
	var i := 0
	var j := 0
	while out.size() < n and (i < trade.size() or j < life.size()):
		if j >= life.size() or (i < trade.size() and int(trade[i].tick) >= int(life[j].tick)):
			var txt := Defs.one_words(Contract.hide_unmet(s, String(trade[i].get("text", "")), tr))
			out.append({"tick": int(trade[i].get("tick", 0)), "civ": int(trade[i].get("civ", -1)), "text": txt, "tip": txt})
			i += 1
		else:
			out.append(life[j])
			j += 1
	return out

## sim.civs.news() about civilizations `tr` has met, newest first, repeats grouped: [{tick (of the newest), civ, text,
## tip}]. Every sentence says only what the event recorded.
static func civ_lines(s, tr) -> Array:
	var out: Array = []
	if s == null or tr == null or s.civs == null or s.civs.life == null or not tr.any_met():
		return out
	var evs: Array = s.civs.news(s.civs.life.news.size())
	var names := _names_by_length(s, tr)
	var groups: Array = []
	var open := {}                       # key -> the group it goes into (groups run newest to oldest)
	for i in range(evs.size() - 1, -1, -1):
		var e: Dictionary = evs[i]
		var cid := int(e.civ)
		if not tr.is_met(cid) or not s.civs.civs.has(cid):
			continue
		var it := _read_event(s, tr, e, names)
		if int(it.n) == 1 and String(it.text).begins_with("1 people "):
			it.text = "1 person " + String(it.text).substr(9)
		it.text = String(it.text).replace(" after 1 days.", " after 1 day.")
		var key := "%d|%s" % [cid, it.group]
		var g = open.get(key)
		if g == null or int(g[0].tick) - int(it.tick) > GROUP_DAYS * Defs.DAY_TICKS:
			g = []
			open[key] = g
			groups.append(g)
		g.append(it)
	for g in groups:
		var tip := ""
		for k in mini(g.size(), TIP_EVENTS):
			tip += ("\n" if k > 0 else "") + ("%s: %s" % [when_text(s, int(g[k].tick)), g[k].text] if g.size() > 1 else String(g[k].text))
		if g.size() > TIP_EVENTS:
			tip += "\nand %d more" % (g.size() - TIP_EVENTS)
		out.append({"tick": int(g[0].tick), "civ": int(g[0].civ), "text": _group_text(s, g), "tip": tip})
	return out

## One event as the player reads it: {tick, civ, kind, group, n (people, 0 = none), dest, text}. The sim's sentence is
## kept where it is plain; codes ("overcrowding") become words. What cannot be read is left out, never guessed.
static func _read_event(s, tr, e: Dictionary, names: Array) -> Dictionary:
	var cid := int(e.civ)
	var nm := String(s.civs.civs[cid].name)
	var kind := String(e.kind)
	var raw := String(e.text)
	var it := {"tick": int(e.tick), "civ": cid, "kind": kind, "group": kind, "n": 0, "dest": "", "text": ""}
	match kind:
		"famine", "famine_end":
			it.group = "famine"
		"growth", "decline":
			it.group = "size"
		"emigrants", "immigrants", "scattered":
			it.n = raw.get_slice(" ", 0).to_int()
	if kind == "emigrants":
		var head := "%d people left %s for " % [it.n, nm]
		var cut := raw.rfind(": ")
		if not raw.begins_with(head) or cut < head.length():
			it.text = "%d people left %s." % [it.n, nm]
			return it
		it.dest = _dest_text(s, tr, raw.substr(head.length(), cut - head.length()))
		if it.dest == "your colony":
			it.group = "emigrants to me"
		var why := raw.substr(cut + 2)
		why = {"crash": "trade at home broke down", "overcrowding": "home was too crowded", "unrest": "unrest at home",
			"collapse": "%s has fallen" % nm}.get(why, _hide_unmet(why, names))
		it.text = "%s%s: %s." % [head, it.dest, why]
		return it
	var txt := _cap(_hide_unmet(raw, names))
	if kind == "crash":
		var p := txt.find("its imports stopped (")
		if p >= 0 and txt.ends_with(")"):
			txt = "%s stopped getting its imports: %s" % [nm, txt.substr(p + 21, txt.length() - p - 22)]
	elif kind == "immigrants" and txt.ends_with(")"):
		var p := txt.rfind(" (")
		var why: String = {"famine": ", fleeing famine", "crash": " after trade at home broke down",
			"overcrowding": ", looking for room", "unrest": ", fleeing unrest", "collapse": " after their home fell",
			"opportunity": ", looking for land and work"}.get(txt.substr(p + 2, txt.length() - p - 3), "")
		txt = txt.substr(0, p) + why
	it.text = txt + "."
	return it

## The line of a group (newest event first): one event = its sentence; repeats are counted.
static func _group_text(s, g: Array) -> String:
	var top: Dictionary = g[0]
	if g.size() == 1:
		return top.text
	var nm := String(s.civs.civs[int(top.civ)].name)
	var people := 0
	var starts := 0
	var one_dest := true
	for it in g:
		people += int(it.n)
		starts += 1 if it.kind == "famine" else 0
		one_dest = one_dest and it.dest == top.dest
	var span := _span_text(s, int(g[g.size() - 1].tick), int(top.tick))
	match String(top.group):
		"harvest":
			return "%s had %d bad harvests %s." % [nm, g.size(), span]
		"famine":
			if starts >= 2:
				return "Famine struck %s %d times %s%s." % [nm, starts, span, "; the last one is over" if top.kind == "famine_end" else ""]
		"crash":
			return "%s lost its imports %d times %s." % [nm, g.size(), span]
		"emigrants", "emigrants to me":
			var to := " for %s" % top.dest if one_dest and top.dest != "" and top.dest != ELSEWHERE else ""
			return "%d people left %s%s in %d groups %s." % [people, nm, to, g.size(), span]
		"immigrants":
			return "%d people settled in %s in %d groups %s." % [people, nm, g.size(), span]
		"scattered":
			return "%d people of fallen %s scattered %s." % [people, nm, span]
	return top.text                      # size, tech: the newest one is how it stands now

## "in one day" / "over 5 days": the calendar days from tick a to tick b, both counted (the days the rows show).
static func _span_text(s, a: int, b: int) -> String:
	var off := (int(s.day) - 1) * Defs.DAY_TICKS + int(s.day_time) - int(s.tick)
	var d := maxi(0, b + off) / Defs.DAY_TICKS - maxi(0, a + off) / Defs.DAY_TICKS + 1
	return "in one day" if d <= 1 else "over %d days" % d

## Where people went, from the name the event recorded: a civ I have met, my own colony, or a player I have met; anyone
## else (or a name nobody has now) is "another land".
static func _dest_text(s, tr, dest: String) -> String:
	var me: int = Contract.me(s)
	if dest == "your colony":            # single player, or a world that was single player then (its player is pid 0)
		return dest if me == 0 else ELSEWHERE
	for cid in s.civs.civ_ids():
		if String(s.civs.civs[cid].name) == dest:
			return dest if tr.is_met(cid) else ELSEWHERE
	var pids: Array = []
	for pid in s.players.size():
		if String(s.civs.civ_name(Player.civ_id_of(pid))) == dest:
			pids.append(pid)
	if pids == [me]:
		return "your colony"
	for pid in pids:
		if pid != me and not tr.is_met(Player.civ_id_of(pid)):
			return ELSEWHERE
	return dest if not pids.is_empty() else ELSEWHERE

## [[civ name, met]] of every civ, longest name first (a name inside a longer one is not taken for it).
static func _names_by_length(s, tr) -> Array:
	var out: Array = []
	for cid in s.civs.civ_ids():
		out.append([String(s.civs.civs[cid].name), tr.is_met(cid)])
	out.sort_custom(func(a, b): return a[0].length() > b[0].length() or (a[0].length() == b[0].length() and a[0] < b[0]))
	return out

## `text` with every civ I have not met named "another land". Names are first swapped for one private-use character
## each, so a met name that contains an unmet one stays whole.
static func _hide_unmet(text: String, names: Array) -> String:
	var said: Array = []
	for nm in names:
		var w: String = nm[0]
		var p := text.find(w) if w != "" else -1
		while p >= 0:
			var q := p + w.length()
			if (p == 0 or not _is_word(text[p - 1])) and (q >= text.length() or not _is_word(text[q])):
				text = text.substr(0, p) + char(0xE000 + said.size()) + text.substr(q)
				said.append(w if nm[1] else ELSEWHERE)
				q = p + 1
			p = text.find(w, q)
	for i in said.size():
		text = text.replace(char(0xE000 + i), said[i])
	return text

static func _is_word(c: String) -> bool:
	return c.to_lower() != c.to_upper() or c.is_valid_int()

## Where the map can show civ `cid`: the tile of its capital, or of its first other settlement, among the ones I have
## found (the map's own marks); [] = I have not found any.
static func place_of(s, cid: int) -> Array:
	var marks = CivMarks.of(s)
	var at: Array = []
	if marks != null:
		for m in marks.list():
			if int(m.civ) == cid and (at.is_empty() or bool(m.capital)):
				at = [int(m.x), int(m.y)]
	return at

## Did the civ news, the settlements found or my seat change since the rows were built? (Four compares a frame.)
func _civ_news_changed(s) -> bool:
	var now := _civ_news_key(s)
	return now[0] != _news_civ[0] or not is_same(now[1], _news_civ[1]) or now[2] != _news_civ[2] or now[3] != _news_civ[3]

func _civ_news_key(s) -> Array:
	var ns: Array = s.civs.life.news if s.civs != null and s.civs.life != null else []
	return [ns.size(), ns.back() if not ns.is_empty() else null, CivMarks.of(s).marks.size(), Contract.me(s)]

func _build_news_rows(s) -> void:
	for row in news_rows:
		news_box.remove_child(row)
		row.queue_free()
	news_rows.clear()
	var tr = Contract.trade(s)
	_news_n = tr.news.size()
	_news_last = tr.news.back() if not tr.news.is_empty() else null
	_news_met = tr.met.size()
	_news_civ = _civ_news_key(s)
	for e in news_lines(s):
		var h := HBoxContainer.new()
		GameTheme.set_sep(h, 3)
		GameTheme.set_min(h, Vector2(0, ROW_H))
		h.clip_contents = true
		h.mouse_filter = Control.MOUSE_FILTER_PASS
		news_box.add_child(h)
		h.tooltip_text = String(e.tip)
		var when := _label(h, when_text(s, int(e.tick)), DIM)
		GameTheme.set_min(when, Vector2(_w.when, 0))
		var l := _label(h, String(e.text), HEADING)
		l.clip_text = true
		l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		if not place_of(s, int(e.civ)).is_empty():
			h.tooltip_text += "\nClick: show on the map"
			h.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
			h.gui_input.connect(_on_news_input.bind(int(e.civ)))
			h.mouse_entered.connect(func(): l.add_theme_color_override(&"font_color", LINK))
			h.mouse_exited.connect(func(): l.add_theme_color_override(&"font_color", HEADING))
		news_rows.append(h)
	no_news_label.visible = news_rows.is_empty()

func _on_news_input(e: InputEvent, cid: int) -> void:
	if e is InputEventMouseButton and e.button_index == MOUSE_BUTTON_LEFT and e.pressed:
		get_viewport().set_input_as_handled()
		_show_on_map.call_deferred(cid)  # after the click: the map menu closes this screen

## Open the map on civ `cid` the way the map key does (main.press_menu closes this screen), then centre it there.
func _show_on_map(cid: int) -> void:
	var at := place_of(sim, cid) if sim != null else []
	var main = get_parent()
	if at.is_empty() or main == null or not main.has_method("press_menu") or main.get("map_view") == null:
		return
	if not main.map_view.visible:
		main.press_menu(main.menus.slot_of("map"))
	if main.map_view.visible:
		main.map_view.center_on(at[0] + 0.5, at[1] + 0.5)

func _icon_line(parent: Control, head: String) -> Array:
	var h := HBoxContainer.new()
	GameTheme.set_sep(h, 2)
	parent.add_child(h)
	var l := _label(h, head, DIM)
	l.vertical_alignment = VERTICAL_ALIGNMENT_TOP
	GameTheme.set_min(l, Vector2(_w.label, 0))
	var f := HFlowContainer.new()
	f.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	h.add_child(f)
	_flows.append(f)
	_flow_sep(f)
	return [h, f]

func _icon(parent: Control, r: int) -> TextureRect:
	var ic := TextureRect.new()
	ic.texture = Inventory.good_icon(r)
	ic.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	ic.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	ic.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	ic.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	ic.mouse_filter = Control.MOUSE_FILTER_PASS
	ic.tooltip_text = _res_name(r)
	GameTheme.set_min(ic, Vector2(ICON, ICON))
	parent.add_child(ic)
	return ic

## A Sell / Buy toggle: sunk with a check mark = yes, raised and empty = no.
func _toggle(parent: Control) -> Button:
	var b := _small_button(parent, "", Vector2(_w.tog, 0))
	b.toggle_mode = true
	b.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
	b.expand_icon = false
	return b

func _small_button(parent: Control, text: String, art_min: Vector2) -> Button:
	var b := Button.new()
	b.text = text
	b.theme_type_variation = &"GameButton"
	b.focus_mode = Control.FOCUS_NONE
	GameTheme.set_font(b, 1)
	if art_min != Vector2.ZERO:
		GameTheme.set_min(b, art_min)
	parent.add_child(b)
	_small.append(b)
	return b

func _label(parent: Control, text: String, color = null) -> Label:
	var l := Label.new()
	l.text = text
	GameTheme.set_font(l, 1)
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	if color != null:
		l.add_theme_color_override(&"font_color", color)
	parent.add_child(l)
	return l

func _wrap(parent: Control, text: String, color = null) -> Label:
	var l := _label(parent, text, color)
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.vertical_alignment = VERTICAL_ALIGNMENT_TOP
	return l

## The compact button look (2 art px side margins, 16 art px tall) and the check mark at `scale`; follows
## window resizes.
func _restyle(scale: int = -1) -> void:
	if scale < 1:
		scale = GameTheme.ui_scale
	var th: Theme = root.theme
	if th == null:
		return
	var styles := {}
	for st in [&"normal", &"hover", &"pressed", &"hover_pressed", &"disabled"]:
		var type := &"GameButton" if th.has_stylebox(st, &"GameButton") else &"Button"
		if not th.has_stylebox(st, type):
			continue
		var sb: StyleBox = th.get_stylebox(st, type).duplicate()
		sb.set_content_margin(SIDE_LEFT, 2 * scale)
		sb.set_content_margin(SIDE_RIGHT, 2 * scale)
		sb.set_content_margin(SIDE_TOP, maxf(0.0, sb.get_content_margin(SIDE_TOP) - scale))
		sb.set_content_margin(SIDE_BOTTOM, maxf(0.0, sb.get_content_margin(SIDE_BOTTOM) - 3 * scale))
		styles[st] = sb
	for b in _small:
		for st in styles:
			(b as Button).add_theme_stylebox_override(st, styles[st])
	var c := Color(1.0, 0.93, 0.76)
	if th.has_color(&"font_pressed_color", &"GameButton"):
		c = th.get_color(&"font_pressed_color", &"GameButton")
	var im := check_image(c)
	im.resize(im.get_width() * scale, im.get_height() * scale, Image.INTERPOLATE_NEAREST)
	_check = ImageTexture.create_from_image(im)
	for L in levers:
		for k in ["sell", "buy"]:
			var b: Button = L[k]
			if b.button_pressed:
				b.icon = _check
	for p in _parts:
		for m in WAYS:
			if (p.ways[m] as Button).button_pressed:
				(p.ways[m] as Button).icon = _check
	for f in _flows:
		if is_instance_valid(f):
			_flow_sep(f)

func _flow_sep(f: Control) -> void:
	f.add_theme_constant_override(&"h_separation", GameTheme.ui_scale)
	f.add_theme_constant_override(&"v_separation", GameTheme.ui_scale)

## The check mark in art px: a 2 px thick tick in `fill` with a 1 px ink ring (as the outlined font).
static func check_image(fill: Color) -> Image:
	var rows := [".....##", "....##.", "##.##..", ".###...", "..#...."]
	var w: int = rows[0].length() + 2
	var h: int = rows.size() + 2
	var im := Image.create_empty(w, h, false, Image.FORMAT_RGBA8)
	var ink := Color(0.07, 0.05, 0.07)
	for y in rows.size():
		for x in rows[y].length():
			if rows[y][x] != "#":
				continue
			for dy in [-1, 0, 1]:
				for dx in [-1, 0, 1]:
					var px: int = x + 1 + dx
					var py: int = y + 1 + dy
					if im.get_pixel(px, py).a < 0.5:
						im.set_pixel(px, py, ink)
	for y in rows.size():
		for x in rows[y].length():
			if rows[y][x] == "#":
				im.set_pixel(x + 1, y + 1, fill)
	return im

static func _res_name(r: int) -> String:
	if r < 0 or r >= Defs.RES_COUNT:
		return "?"
	return String(Defs.RES_NAMES[r]).capitalize()

static func _cap(s: String) -> String:
	return s if s == "" else s[0].to_upper() + s.substr(1)
