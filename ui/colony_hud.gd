extends CanvasLayer
## Colony HUD: resource bar (top), the menu bar (bottom centre, ui/menu_bar.gd: keys 1-9 open the game's
## menus; above it the recent-buildings strip and the name of the building in hand; lane menubar 12-05),
## the compact pack display, the building panel (right-click a building: workers - / +) and the
## placement tip. Look = our own theme (ui/game_theme.gd type variations), not Minecraft's.
## Buttons are FOCUS_NONE so game keys stay with main.gd. Signals -> main -> commands.
##
## Draw cache (perf lane): the resource bar, menu bar column (`_hotbar_col`) and pack box are ~120 draw calls (icon atlas,
## font and stylebox textures alternate, so nothing batches): ~1.3 ms a frame on the Intel UHD. Their
## RenderingServer canvas items are re-parented into an off-screen SubViewport (`_cache_vp`) that only
## re-renders when something in them changes (redraw / resize / visibility signals, refresh(), the name
## fade); one CanvasItem (`_cache_view`) draws the cached regions back with premultiplied-alpha blending
## (same pixels as drawing them live). The Control nodes stay where they are, so input, tooltips, layout
## and every rect are unchanged. The building panel and the placement tip (hover states) are drawn live.

signal workers_delta(delta: int)
signal cancel_pressed
signal close_pressed
signal command(cmd: Dictionary)      # the building panel's automation rules (main enqueues it)
signal crew_move(aid: int)           # lane bldg-crew: a crew row's Move (cit_ui opens the Government roster's picker)
signal crew_toast(text: String)      # lane bldg-crew: why Add crew sent nobody (main toasts it)
signal place_pressed(kind: String)   # lane simp-a: the red line's next step ("Place dock"): main puts it in the hand

const Defs = preload("res://sim/defs.gd")
const WeatherChip = preload("res://ui/weather_chip.gd")   # lane sun-l6: drought_line
const GameTheme = preload("res://ui/game_theme.gd")
const PixelFont = preload("res://ui/theme/pixel_font.gd")
const SurvivalHud = preload("res://ui/survival_hud.gd")   # lane play-fix: one storage word (banner, bar)
const Contract = preload("res://ui/contract.gd")
const Outposts = preload("res://sim/outposts.gd")   # v0.2.3 outposts (lane out-ui): the outpost panel's store lines
const UiApi = preload("res://sim/citizens/ui_api.gd")  # lane cit-ui2: the citizens line (read-only)
const EconUi = preload("res://ui/econ/econ_ui.gd")   # lane v021-topbar: short numbers, share prices
const Inventory = preload("res://ui/inventory.gd")   # shared ArtSet icons (+ placeholder chips)
const OwnMarks = preload("res://game/art/own_marks.gd")   # lane pub-priv-hud: the public brass for the counts
const OwnView = preload("res://game/ownership_view.gd")     # lane owner-panel: who owns a building
const BusinessPage = preload("res://ui/econ/page_business.gd")   # lane owner-panel: its staff words
const AutomationPanel = preload("res://ui/automation_panel.gd")
const Automation = preload("res://sim/automation.gd")       # read-only (in_cap)
const Industry = preload("res://sim/industry.gd")
const Levels = preload("res://sim/levels.gd")
const Growth = preload("res://sim/levels_growth.gd")          # cross-fix c4: is a company working in it
const CitizenView = preload("res://game/citizen_view.gd")   # nits-1224: tip_spot (the build tip steps off labels)
const LevelsPanel = preload("res://ui/levels_panel.gd")     # v0.2.4 LV-D: level, next level, Upgrade / Cancel
const CharterPanel = preload("res://ui/charter_panel.gd")   # lane charter: the Town Hall's "Sign the town charter"
const LinesPanel = preload("res://ui/transport/lines_panel.gd")   # v0.2.3 j1: a port's [Lines] [Board] row
const PadPanel = preload("res://ui/pad_panel.gd")
const Charter = preload("res://sim/charter.gd")              # lane charter2: a chartered hall stays
const Power = preload("res://sim/power.gd")
const BldgCrew = preload("res://ui/bldg_crew.gd")             # lane bldg-crew: who works here (citizens worlds)
const Orders = preload("res://sim/orders.gd")                 # lane fix-screens: idle_parts (read-only can_work)
const DC = preload("res://sim/citizens/defs_cit.gd")          # lane fix-screens: DC.Job.NONE = resting
const ArmsMarketPanel = preload("res://ui/arms_market_panel.gd")   # v0.2.1 L20: a private arms shop's lines
const PrivStore = preload("res://sim/citizens/storage.gd")    # lane v022-storage: which kinds are stores
const Bridges = preload("res://sim/bridges.gd")               # v0.2.2: a bridge's lines and its Upgrade button
const Commands = preload("res://sim/commands.gd")
const CrewSail = preload("res://sim/crew_sail.gd")           # v0.2.3 crew boats: how crews reach an island claim
const DTr = preload("res://sim/transport/defs_transport.gd")
const ColonySim = preload("res://sim/colony.gd")             # lane fix-1222: company_keeps
const ShutIn = preload("res://sim/shut_in.gd")               # lane closed-off: is there a way in
## Stage 3 statuses (colony.building_status) the panel spells out ("on fire" has its own line).
## Lane fs-rc (3b): plus a firm building's state in a chartered town (fs-fix-econ #4, HostColony.FIRM_WHY + "firm
## resting"; tests/test_fs_rc.gd keeps the two lists in step).
const MID_CLEAR := 80  # art px: a scrolling middle part at least this tall keeps the panel above the hotbar, else it may cover it
const LOW_SCREEN := 360         # art px: a window lower than the HUD is laid out for (a phone on its side)
const MID_MIN := 24    # art px: the scrolling middle part is never shorter
const INFO_MIN := 33   # art px: three lines of a building's details always show (they scroll in a panel too tall to fit)
const HINT_REMOVE := "Hold left click to remove it."           # all of the hint where the details would scroll (_fit_info)
const HINT_STORE := HINT_REMOVE + " The goods go back into storage."
const INFO_LINE := 11  # art px: one line of them, when the reason line stands above
## small-9: reason lines that are no fault (it rests on purpose, or runs slower): plain ink, not red.
const CALM := ["Status: paused", "Status: leaves", "Status: worn", "Status: the town saves", "Status: firm at work",
	"Status: firm setting up", "Status: firm resting", "Power "]
const S3_STATUS := ["no power", "low power", "no fuel", "target reached", "deposit used up", "no deposit",
	"no research set", "worn", "firm setting up", "firm at work: sells at market", "firm resting: no buyers",
	"firm resting: short of money", "firm closing down", "firm resting",
	"storage full", "nothing in range", "no fields", "no orders"]   # v030-clicks 13: why a crew stands idle ("waiting for X" too)
## Lane ui-follow: the next step after a deposit status, so the panel says what to do, not only what is wrong.
const DEPOSIT_NEXT := {"no deposit": "build the mine on an ore or coal deposit (the marked ground)"}
const GameMenuBar = preload("res://ui/menu_bar.gd")

const BASIC_RES := 4                 # logs, stone, food, planks always show; the rest once the colony has had some
# lane v021-topbar: the top bar is one slim ticker row + one people row; the full grid drops down on a click.
const TICK_W := 250                  # art px: the ticker row's width (= the bar's: it no longer grows with the goods)
const PEOPLE_LINE := 48               # chars: a longer compact people line breaks in two (~250 art px at size 14)
const BAR_X := 146                   # art px: the bar's left edge, right of the survival clock card (at least 4 art past its end)
const TICK_SPEED_MOVE := 20.0        # art px a second, right to left, between rests (v023-topbar; was a steady 9)
const TICK_HOLD := 2.0               # s a scrolling ticker rests between moves, a good flush at its left edge
const TICK_GAP := 9                  # art px between ticker items (and between the loop's end and its start)
const TICK_FADE := 6                 # art px: v021-fixup, a scrolling strip fades in / out over this at each end
const TICK_POLL_MS := 500            # the ticker's counts and prices are re-read at most this often
const TICK_ICON := 12                # art px: the ticker's icons (the grid keeps 16)
const PIN_MAX := 3                   # shortages pinned at the row's left end; more = "+N"
const TICK_STOCKS := 8               # listed companies on the ticker (largest market value first)
const TICK_TIP := "Click: every good, with the public and families' shares (Esc closes)"
const UP := Color(0.18, 0.5, 0.16)   # a share price up since yesterday's close (dark green on the light ResourceBar)
const DOWN := Color(0.72, 0.14, 0.1) # down; also the pinned shortages (dark red, readable on the parchment)
const WARN := Color(0.66, 0.12, 0.08) # dark red on the light ResourceBar / parchment
const RES_COLUMNS := 6               # resource chips per row: all 11 = 2 rows, ~240 art px wide
const PANEL_WRAP := 150              # art px: the building panel's long lines wrap at its width, at least this
const TITLE_MIN := 117               # art px: the building panel's title, beside its level badge and the x
const BADGE_ART := 12               # art px: the speed/zoom badge's line in the right column (main places it)
const PANEL_MAX := 210               # art px: it widens up to this into the free column right of the resource bar
const WATCH_META := &"_hud_watch"        # _watch: the on_change a node is already wired to

var root: Control                    # every HUD control lives under this (one theme owner)
var crew = null                      # lane bldg-crew: ui/bldg_crew.gd, made on the first citizens-world panel
var cit_label: Label                 # lane cit-ui2: third row, citizens worlds only (public / families stock, approval)
var _cit_next := 0
const CIT_POLL_MS := 500
var people := PackedInt32Array()     # lane v021-J4: the jobs-on people chip's parts (UiApi.people_parts; tests read it)
var _people_t := ""                  # its text, recomputed every CIT_POLL_MS (jobs-on worlds only)
var _people_next := 0
var _shown := PackedInt32Array()     # lane v021-topbar: this refresh's shown count per good (the public share with citizens on)
var _res_had := PackedByteArray()    # a good whose shown count was ever above 0 (only those pin red at 0: no "0 planks" at landing)
var _info_row: HBoxContainer = null  # row 3: storage bar + "58k / 82k", approval, FULL / hungry (shown when any is)
var tick_renders := 0                # strip re-renders (tests / bench: only on a change)
var _badge: HBoxContainer = null     # lane v021-J4: the building panel's Public / Private badge (jobs-on worlds only)
var _badge_key := ""
var res_label: Label                 # second row of the resource bar: colonists, storage, FULL / hungry
var _res_counts: Array = []          # one Label per resource (Res order)
var _res_icons: Array = []           # one TextureRect per resource
var _res_chips: Array = []           # icon + count box per resource
var _res_seen: Array = []            # the colony has held some of it (stays shown after)
var _res_bar: PanelContainer
# lane v021-topbar: the ticker. `_tick_strip` (every item, laid out once in the main tree for theme and layout) draws
# only into `_tick_vp`, re-rendered when an item changes (at most every TICK_POLL_MS); `_tick_view` (live, over
# `_tick_slot`) draws that one texture at a scrolling offset: 1-2 texture draws a frame, no relayout, no strings.
var _grid: GridContainer             # the full grid of every seen good (the old bar), dropped down on a click
var _tick_row: HBoxContainer         # pinned shortages + the scrolling window; hover pauses, click opens the grid
var _tick_slot: Control              # the scrolling window's place in the bar
var _tick_strip: HBoxContainer
var _tick_vp: SubViewport
var _tick_view: TickerView
var _tick_items: Array = []          # per resource: [item HBox, count Label]
var _tick_stocks: Array = []         # per stock slot: [item HBox, Label, Arrow]
var _tick_next := 0
var _tick_dirty := 0
var _tick_hover := false
var _pin_box: HBoxContainer
var _pin_div: ColorRect              # lane v021-govfix F4: between the pins and the scroll (shows with the pins)
var _pins: Array = []                # [chip, icon, count] x PIN_MAX
var _pin_more: Label
var pinned: Array = []               # resources pinned now (tests)
var tick_shown: Array = []           # resources scrolling now (tests)
var tick_quotes: Array = []          # [sym, price mills, prev close mills] on the ticker now (tests)
var _people_row: HBoxContainer
var _store_bar: ProgressBar
var _store_label: Label
var _alert_label: Label              # "FULL" / "Hungry 80%" on the people row (jobs-on worlds)
var menu_bar                         # ui/menu_bar.gd: the bottom column (bar + recent strip + hand name); = _hotbar_col
var hotbar_box: PanelContainer       # the bar's tray (menu_bar.bar)
var slots: Array = []                # the 9 menu slots (menu_bar.slots)
var item_name: Label                 # the hand's name (menu_bar.item_name)
var pack_box: PanelContainer
var pack_label: Label
var _pack_bar: ProgressBar
var pack_hidden := false             # Build mode's "not as the person" (game/build_mode.gd sync_hero_bars)
var _pack_on := false                # the hero has a pack (last refresh)
var _map: CanvasItem                 # main's map view (lane polish): the Pack bar hides while the map is up
var panel: PanelContainer
var tip: Label
var _tip_box: PanelContainer
var _title: Label
var _why: Label                      # small-9: why the open building stands still (building_parts)
var _info: Label
var _mid_box: ScrollContainer    # details, crew, automation, levels: scrolls when even short details leave the panel past the screen
var _mid: VBoxContainer
var _to_levels := false          # the level details were just unfolded: scroll to them
var _info_box: ScrollContainer   # holds _info; scrolls it when the whole panel can't fit under the badge
var _alert: Label                  # red line above the info: colonists can't reach this building (simfix4 "unreachable")
var _alert_fix: Button             # lane simp-a: the red line's next step, "Place dock" (shown with NO_CREW_ROUTE only)
var _workers_row: HBoxContainer
var _workers_label: Label
var _cancel: Button
var _hint: Label
var _upgrade: Button                 # v0.2.2: a finished bridge's "Upgrade to ..." (Commands.bridge_upgrade)
var _upgrade_id := 0
var _upgrade_sim = null
var auto                             # ui/automation_panel.gd inside the building panel (stage 3 rules)
var pad_row                          # SPACE: ui/pad_panel.gd (my finished launch pads only)
var ports_row                        # v0.2.3 j1: LinesPanel.Row (finished ports of mine only)
var levels                           # ui/levels_panel.gd inside the building panel (v0.2.4 LV-D: kinds with levels)
var charter                          # ui/charter_panel.gd inside the building panel (lane charter: Town Hall only)
var rent_store: Button               # lane v022-storage: "Rent out spare space" on a public store (jobs on, before the charter)
var _rent_id := 0                    # the store rent_store acts on
var _rent_on := false                # it is listed for rent now (the sim's state, re-read every refresh)
var _rent_tick := 0
var _hotbar_col: VBoxContainer       # = menu_bar (name kept: the cache and the panel/tip placement read it)
var cache_on := false                # the static parts render through _cache_vp (see the header)
var cache_renders := 0               # cache re-renders so far (tests / bench)
var _cache_vp: SubViewport
var _cache_view: Control
var _dirty := 0                      # frames left to re-render the cache (2: containers sort a frame late)

## Draws the cached HUD regions (premultiplied: the SubViewport stores colour already times alpha).
class CacheView extends Control:
	var tex: Texture2D
	var rects: Array = []
	var extra: Array = []            # [texture, screen rect] of the extra group (minimap), drawn on top
	func _draw() -> void:
		if tex == null:
			return
		for r: Rect2 in rects:
			draw_texture_rect_region(tex, r, r)
		if not extra.is_empty():
			draw_texture_rect_region(extra[0], extra[1], Rect2(Vector2.ZERO, extra[1].size))

## Lane v021-topbar: the ticker's window. Draws the prebuilt strip texture (premultiplied, from _tick_vp) at the
## scroll offset: the strip's tail, then its head again (the loop), never more than 2 draws. Content narrower than the
## window stands still, centred (a young colony's 4 goods need no scrolling).
class TickerView extends Control:
	var tex: Texture2D
	var content_w := 0.0                 # px: the items' width in the texture
	var loop_w := 0.0                    # px: content + one gap (the texture's width)
	var tex_h := 0.0
	var off := 0.0                       # px scrolled, 0..loop_w
	var drawn := -1.0
	var fade_px := 0.0                   # v021-fixup: soft edges while scrolling (set by _place_ticker)
	var _fade_set := Vector2(-1, -1)     # (width, fade) last sent to the shader
	# v023-topbar (lead QA at 1280 with every good at 10k: ".0k  9,999" — the first good cut at the left edge): a
	# scrolling strip moves one good at a time and rests between moves with a good flush at the left edge, drawing
	# only the goods that fit whole. Lane nits-1224 (look-1223 #24: half a good at both ends while it moved): moving, it
	# draws only the whole goods too.
	var stops := PackedFloat32Array()    # px: each good's left edge in the strip (ascending; loop_w closes the loop)
	var gap := 0.0                       # px between goods (the strip's separation)
	var stop_i := 0                      # the stop `off` last rested on (or is moving away from)
	var hold := 0.0                      # s left at rest (> 0 = resting)
	var shown_w := 0.0                   # px of the window drawn at rest (whole goods only)
	func scrolls() -> bool:
		return content_w > size.x
	func at_rest() -> bool:
		return not scrolls() or hold > 0.0
	## The next stop past stop_i (loop_w when stop_i is the last: off wraps to 0 there).
	func next_stop() -> float:
		return stops[stop_i + 1] if stop_i + 1 < stops.size() else loop_w
	## Rest at stop i: off on its left edge, only the whole goods from there that fit the window are drawn.
	func rest_at(i: int, sec: float) -> void:
		stop_i = clampi(i, 0, maxi(0, stops.size() - 1))
		off = stops[stop_i] if not stops.is_empty() else 0.0
		hold = sec
		var w := whole_span().y
		shown_w = w if w > 0.0 else size.x
		queue_redraw()
	## The part of the window (px from its left edge: from, to) that holds the goods wholly inside it at this scroll
	## offset. (0, 0) = none fits whole (a window narrower than one good).
	func whole_span() -> Vector2:
		var n := stops.size()
		var o := floorf(off)
		var i := 0                         # the first good that starts at or after the window's left edge
		while i < n and stops[i] < o:
			i += 1
		var span := Vector2.ZERO
		for j in n:
			var k := (i + j) % n
			var s := stops[k] - o
			if s < 0.0:
				s += loop_w
			var e := s + (stops[k + 1] if k + 1 < n else loop_w) - stops[k] - gap
			if e > size.x:
				break
			if j == 0:
				span.x = s
			span.y = e
		return span
	## v021-fixup (Owen QA: "the strip clips the first good's count at its left edge"): soft edges over fade_px, only
	## while the window is too narrow for even one whole good: whole goods have no cut edge to soften.
	func _sync_fade(cut: bool) -> void:
		var want := Vector2(size.x, fade_px if cut else 0.0)
		if want != _fade_set and material is ShaderMaterial:
			_fade_set = want
			(material as ShaderMaterial).set_shader_parameter(&"width", want.x)
			(material as ShaderMaterial).set_shader_parameter(&"fade", want.y)
	func _draw() -> void:
		var span := whole_span() if scrolls() else Vector2(0.0, size.x)
		_sync_fade(span.y <= 0.0)
		if tex == null or content_w <= 0.0:
			return
		var h := minf(tex_h, size.y)
		var y := floorf((size.y - h) / 2.0)
		if not scrolls():
			var x := floorf((size.x - content_w) / 2.0)
			draw_texture_rect_region(tex, Rect2(x, y, content_w, h), Rect2(0, 0, content_w, h))
			return
		if span.y <= 0.0:
			span.y = size.x
		var o := fmod(floorf(off) + span.x, loop_w)
		var win := span.y - span.x
		var first := minf(loop_w - o, win)
		draw_texture_rect_region(tex, Rect2(span.x, y, first, h), Rect2(o, 0, first, h))
		if first < win:
			var rest := win - first
			draw_texture_rect_region(tex, Rect2(span.x + first, y, rest, h), Rect2(0, 0, rest, h))

## A share price's mark since yesterday's close: a small up (green) or down (red) triangle, a dash when flat.
class Arrow extends Control:
	var dir := 0
	func set_dir(d: int) -> void:
		if d != dir:
			dir = d
			queue_redraw()
	func _draw() -> void:
		var w := size.x
		var h := size.y
		var m := floorf(h * 0.2)
		if dir > 0:
			draw_colored_polygon(PackedVector2Array([Vector2(0, h - m), Vector2(w, h - m), Vector2(w / 2.0, m)]), UP)
		elif dir < 0:
			draw_colored_polygon(PackedVector2Array([Vector2(0, m), Vector2(w, m), Vector2(w / 2.0, h - m)]), DOWN)
		else:
			draw_rect(Rect2(0, floorf(h / 2.0) - 1.0, w, 2.0), Color(0.7, 0.68, 0.62))

## A building kind's 16x16 UI icon (ArtSet; placeholder until the art lands).
static func icon(kind: String) -> Texture2D:
	if kind == "" or not (Defs.has_kind(kind) or kind == Contract.ROAD):
		return null
	return Inventory.icon(kind)

func _ready() -> void:
	layer = 5
	root = Control.new()
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var scaler := GameTheme.apply(root)      # first: sets GameTheme.ui_scale for the build below
	scaler.rescaled.connect(func(_s): _layout())
	add_child(root)
	_build_resource_bar()
	_build_hotbar()
	_build_panel()
	_tip_box = PanelContainer.new()
	_tip_box.theme_type_variation = &"GameTooltip"
	_tip_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_tip_box.visible = false
	root.add_child(_tip_box)
	tip = _label(_tip_box, 13)
	_layout()
	_setup_cache()
	var mv = get_parent().get("map_view") if get_parent() != null else null
	if mv is CanvasItem:
		_map = mv
		mv.visibility_changed.connect(_sync_pack)

## Places everything that sits at code offsets (in art px, so 720p and 1080p look the same).
func _layout() -> void:
	var k := GameTheme.ui_scale
	_fit_bar()
	_hotbar_col.reset_size()
	_hotbar_col.set_anchors_and_offsets_preset(Control.PRESET_CENTER_BOTTOM, Control.PRESET_MODE_MINSIZE, 4 * k)
	menu_bar.place_recent()
	pack_box.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	pack_box.offset_left = 6 * k
	pack_box.offset_right = (6 + 125) * k
	pack_box.offset_bottom = -(4 + 24 + 10 + 20) * k
	pack_box.offset_top = pack_box.offset_bottom - 17 * k
	_place_panel()

func _label(parent: Node, size: int) -> Label:
	var l := Label.new()
	GameTheme.set_font(l, 1 if size < 22 else 2)
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(l)
	return l

func _button(parent: Node, text: String) -> Button:
	var b := Button.new()
	b.text = text
	b.focus_mode = Control.FOCUS_NONE
	b.theme_type_variation = &"GameButton"
	GameTheme.set_font(b, 1)
	parent.add_child(b)
	return b

## Lane v021-topbar (Owen 12-11: "this top is way to cluttered"): the top bar is two slim rows, TICK_W art px wide.
## Row 1, the ticker: every good the colony has held (the _res_seen rule; basics first) as icon + count, scrolling
## slowly right to left in a loop, and once the exchange is open the largest listed companies' share prices with an
## up / down mark since yesterday's close. Shortages (a seen good at 0, food under a day's eating) never scroll: they
## sit pinned at the row's left end in red. Hover pauses; a click drops the full grid (the old bar: every chip with its
## public / families tooltip) under the bar; a click again or Esc closes it.
## Row 2, the people row: "408 people · 257 working · 51 looking · 100 home", approval, storage as a thin fill bar with
## short numbers; families and the public / family stores are its hover. Worlds without wage jobs keep the colonists /
## storage line there.
func _build_resource_bar() -> void:
	var bar := PanelContainer.new()
	_res_bar = bar
	bar.theme_type_variation = &"ResourceBar"
	bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(bar)
	var col := VBoxContainer.new()
	col.mouse_filter = Control.MOUSE_FILTER_IGNORE
	GameTheme.set_sep(col, 1)
	bar.add_child(col)
	_tick_row = HBoxContainer.new()
	_tick_row.name = "Ticker"
	GameTheme.set_sep(_tick_row, 4)
	GameTheme.set_min(_tick_row, Vector2(TICK_W, TICK_ICON + 2))
	_tick_row.mouse_filter = Control.MOUSE_FILTER_STOP
	_tick_row.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	_tick_row.tooltip_text = TICK_TIP
	_tick_row.mouse_entered.connect(_hover_ticker.bind(true))
	_tick_row.mouse_exited.connect(_hover_ticker.bind(false))
	_tick_row.gui_input.connect(_on_tick_input)
	col.add_child(_tick_row)
	_pin_box = HBoxContainer.new()
	GameTheme.set_sep(_pin_box, 4)
	_pin_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_pin_box.visible = false
	_tick_row.add_child(_pin_box)
	for i in PIN_MAX:
		var pc := _chip(_pin_box, Inventory.good_icon(0), TICK_ICON, 14)
		pc[2].add_theme_color_override("font_color", DOWN)
		pc[0].visible = false
		_pins.append(pc)
	_pin_more = _label(_pin_box, 14)
	_pin_more.add_theme_color_override("font_color", DOWN)
	_pin_more.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_pin_more.visible = false
	# lane v021-govfix F4: a thin divider (with the box's gap each side) so the pinned shortages read apart from the
	# scrolling window instead of running into its first item.
	_pin_div = ColorRect.new()
	_pin_div.name = "PinDivider"
	_pin_div.color = Color(DOWN, 0.45)
	_pin_div.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_pin_div.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	GameTheme.set_min(_pin_div, Vector2(1, TICK_ICON))
	_pin_box.add_child(_pin_div)
	_tick_slot = Control.new()
	_tick_slot.name = "TickerSlot"
	_tick_slot.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_tick_slot.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_tick_row.add_child(_tick_slot)

	_people_row = HBoxContainer.new()
	_people_row.name = "PeopleRow"
	GameTheme.set_sep(_people_row, 5)
	_people_row.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	_people_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	col.add_child(_people_row)
	res_label = _label(_people_row, 14)
	res_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_info_row = HBoxContainer.new()      # row 3: storage, approval, alerts (centred under the people line)
	_info_row.name = "InfoRow"
	GameTheme.set_sep(_info_row, 5)
	_info_row.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	_info_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_info_row.visible = false
	col.add_child(_info_row)
	cit_label = _label(_info_row, 14)    # lane cit-ui2 -> v021-topbar: "Approval 75" (citizens worlds); the rest is its hover
	cit_label.name = "CitLine"
	cit_label.modulate = Color(1, 1, 1, 0.85)
	cit_label.visible = false
	_store_bar = ProgressBar.new()       # the theme's slim carved bar
	_store_bar.name = "StoreBar"
	_store_bar.show_percentage = false
	GameTheme.set_min(_store_bar, Vector2(34, 6))
	_store_bar.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_store_bar.mouse_filter = Control.MOUSE_FILTER_PASS
	_store_bar.visible = false
	_info_row.add_child(_store_bar)
	_store_label = _label(_info_row, 14)
	_store_label.modulate = Color(1, 1, 1, 0.85)
	_store_label.visible = false
	_alert_label = _label(_info_row, 14)
	_alert_label.add_theme_color_override("font_color", WARN)
	_alert_label.visible = false

	_grid = GridContainer.new()          # the full grid: every seen good, RES_COLUMNS a row (hidden until a click)
	_grid.name = "Grid"
	_grid.columns = RES_COLUMNS
	_grid.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	GameTheme.set_sep(_grid, 4)
	_grid.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_grid.visible = false
	col.add_child(_grid)
	for r in Defs.RES_COUNT:
		var c := _chip(_grid, Inventory.good_icon(r), 16, 16)
		var chip: HBoxContainer = c[0]
		chip.tooltip_text = String(Defs.RES_NAMES[r]).capitalize()
		chip.mouse_filter = Control.MOUSE_FILTER_PASS
		c[1].mouse_filter = Control.MOUSE_FILTER_PASS
		_res_chips.append(chip)
		_res_icons.append(c[1])
		_res_counts.append(c[2])
		_res_seen.append(r < BASIC_RES)
		chip.visible = r < BASIC_RES
	_build_ticker()

## icon + count, vertically centred: [HBox, TextureRect, Label].
func _chip(parent: Node, tex: Texture2D, icon_art: int, font: int) -> Array:
	var chip := HBoxContainer.new()
	GameTheme.set_sep(chip, 1)
	chip.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(chip)
	var ic := TextureRect.new()
	ic.texture = tex
	GameTheme.set_min(ic, Vector2(icon_art, icon_art))
	ic.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	ic.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	ic.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	ic.mouse_filter = Control.MOUSE_FILTER_IGNORE
	ic.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	chip.add_child(ic)
	var l := _label(chip, font)
	l.text = "0"
	l.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	return [chip, ic, l]

## The ticker's strip (one item per good, TICK_STOCKS share prices) and the live window that scrolls its texture.
func _build_ticker() -> void:
	_tick_strip = HBoxContainer.new()
	_tick_strip.name = "TickerStrip"
	GameTheme.set_sep(_tick_strip, TICK_GAP)
	_tick_strip.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_tick_strip.position = Vector2.ZERO
	root.add_child(_tick_strip)
	for r in Defs.RES_COUNT:
		var c := _chip(_tick_strip, Inventory.good_icon(r), TICK_ICON, 14)
		c[0].visible = false
		_tick_items.append([c[0], c[2]])
	for i in TICK_STOCKS:
		var it := HBoxContainer.new()
		GameTheme.set_sep(it, 2)
		it.mouse_filter = Control.MOUSE_FILTER_IGNORE
		it.visible = false
		_tick_strip.add_child(it)
		var l := _label(it, 14)
		l.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		var a := Arrow.new()
		a.mouse_filter = Control.MOUSE_FILTER_IGNORE
		GameTheme.set_min(a, Vector2(5, 5))
		a.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		it.add_child(a)
		_tick_stocks.append([it, l, a])
	_tick_vp = _new_cache_vp("TickerStrip")
	_tick_vp.size = Vector2i(8, 8)
	_tick_view = TickerView.new()
	_tick_view.name = "TickerView"
	_tick_view.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_tick_view.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	var m := ShaderMaterial.new()        # premultiplied blend (the strip texture is), + the soft scroll edges
	m.shader = _tick_fade_shader()
	_tick_view.material = m
	_tick_view.tex = _tick_vp.get_texture()
	root.add_child(_tick_view)
	_tick_slot.item_rect_changed.connect(_place_ticker)
	_res_bar.item_rect_changed.connect(_place_ticker)
	_res_bar.visibility_changed.connect(_place_ticker)
	_tick_strip.tree_entered.connect(func(): _attach_strip.call_deferred())
	_attach_strip()

func _attach_strip() -> void:
	if _tick_strip.is_inside_tree():
		RenderingServer.canvas_item_set_parent(_tick_strip.get_canvas_item(), _tick_vp.find_world_2d().canvas)
		_tick_dirty = 2

## The bottom column is the menu bar (ui/menu_bar.gd); main wires its registry (menu_bar.setup) and signals.
func _build_hotbar() -> void:
	menu_bar = GameMenuBar.new()
	menu_bar.on_modulate = mark_dirty     # modulate changes (fade, locks) send no redraw signal
	_hotbar_col = menu_bar
	root.add_child(menu_bar)
	root.add_child(menu_bar.recent_box)   # the recent strip: left of the bar on its row (menu_bar.place_recent)
	item_name = menu_bar.item_name
	hotbar_box = menu_bar.bar
	slots = menu_bar.slots

	# Compact pack display: just right of the hotbar's top edge (health sits on the left, survival HUD).
	pack_box = PanelContainer.new()
	pack_box.theme_type_variation = &"ResourceBar"
	pack_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(pack_box)
	var pr := HBoxContainer.new()
	pr.mouse_filter = Control.MOUSE_FILTER_IGNORE
	pack_box.add_child(pr)
	pack_label = _label(pr, 14)
	_pack_bar = ProgressBar.new()                 # the theme's slim carved bar
	_pack_bar.show_percentage = false
	GameTheme.set_min(_pack_bar, Vector2(45, 7))
	_pack_bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_pack_bar.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_pack_bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	pr.add_child(_pack_bar)
	pack_box.visible = false

## The Pack bar shows when the hero has a pack, unless Build mode or the map is up (lane polish). On change only.
func set_pack_hidden(v: bool) -> void:
	pack_hidden = v
	_sync_pack()

func _sync_pack() -> void:
	pack_box.visible = _pack_on and not pack_hidden and not (_map != null and _map.visible)

## The building in hand + the recent strip (main). The column hugs its content again when the strip hides.
var _hand := ""                      # the building in hand ("" = none): left click places it, so nothing says "remove"

## The charter section changed by a press: the rest of the panel follows at once, not at the next refresh.
func _charter_changed() -> void:
	if panel.visible and _upgrade_sim != null and charter.building_id >= 0:
		show_building(_upgrade_sim, charter.building_id)

func set_hand(kind: String, recent: Array, lv := -1, off_lv := -1) -> void:
	_hand = kind
	var was: bool = menu_bar.recent_box.visible
	menu_bar.set_hand(kind, recent, lv, off_lv)
	if menu_bar.recent_box.visible != was:
		_hotbar_col.reset_size()
		_hotbar_col.set_anchors_and_offsets_preset(Control.PRESET_CENTER_BOTTOM, Control.PRESET_MODE_MINSIZE, 4 * GameTheme.ui_scale)

func _process(delta: float) -> void:
	_process_ticker(delta)
	_update_cache()

static func cost_text(cost) -> String:
	return Contract.cost_text(cost)

## The top bar (ticker + people row; the grid's chips), pack display and (if open) the selected building's panel.
func refresh(sim, selected_id: int) -> void:
	var c = Contract.colony(sim)
	if c == null:                         # lane space2: a visitor has no stores and no people to count
		_res_bar.visible = false
		_no_colony = true
		panel.visible = false
		menu_bar.refresh_locks(sim)
		_refresh_pack(sim)
		return
	if _no_colony:
		_no_colony = false
		_res_bar.visible = true
	var s: Array = c.stock
	var relayout := false
	var cit = UiApi.cit(sim)              # lane pub-priv-hud: citizens on = the counts are the public share
	if _shown.size() != Defs.RES_COUNT:
		_shown.resize(Defs.RES_COUNT)
		_res_had.resize(Defs.RES_COUNT)
	for r in Defs.RES_COUNT:
		var n := int(s[r])
		var shown := n
		if cit != null:
			shown = clampi(int(cit.public_stock(r)), 0, n)
		_shown[r] = shown
		_res_pub_mark(r, cit != null, n, shown, stone_text(c) if r == Defs.Res.STONE else "")
		var txt := str(shown)
		if _res_counts[r].text != txt:
			relayout = relayout or (_grid.visible and _res_counts[r].text.length() != txt.length())
			_res_counts[r].text = txt
		var ca := 1.0 if shown > 0 else 0.5                    # empty (or none public) but known: dimmed, still there
		if _res_chips[r].modulate.a != ca:
			_res_chips[r].modulate.a = ca
			mark_dirty()
		if n > 0:
			_res_seen[r] = true
		if shown > 0:
			_res_had[r] = 1
		if _res_chips[r].visible != _res_seen[r]:
			_res_chips[r].visible = _res_seen[r]
			relayout = relayout or _grid.visible
	relayout = _refresh_people(sim, c) or relayout
	if Time.get_ticks_msec() >= _tick_next:
		_tick_next = Time.get_ticks_msec() + TICK_POLL_MS
		relayout = _refresh_ticker(sim, c) or relayout
	if relayout or _bar_refit or absf(_res_bar.position.x - _bar_x()) > 0.5:   # shrink/grow to the content; follow the clock card
		_bar_refit = false
		_fit_bar()
	menu_bar.refresh_locks(sim)          # menu locks/hints + recent buildings still to research (on change only)
	_refresh_pack(sim)
	if panel.visible:
		show_building(sim, selected_id)

var _no_colony := false                  # lane space2: the resource bar is off because I have no colony here

func _refresh_pack(sim) -> void:
	_pack_on = Contract.has_pack(sim)
	_sync_pack()
	if _pack_on:
		var tot := Contract.pack_total(sim)
		var lim := maxi(1, Contract.pack_limit(sim))
		pack_label.text = "Pack %d/%d " % [tot, lim]
		_pack_bar.max_value = lim
		_pack_bar.value = tot
		_warn(pack_label, tot >= lim)

## Lane v021-topbar: the bar sits top-left, just right of the survival clock card (not centred: a centred bar ran
## under the building panel's column at 720p and pushed it down onto the hotbar). Ends ~410 art px, left of the
## panel column (441), the badge (524) and the minimap at every size.
var _bar_refit := false                  # v023-topbar: the window changed size: the next refresh re-fits the bar
func _fit_bar() -> void:
	var k := GameTheme.ui_scale
	_res_bar.reset_size()
	_res_bar.set_anchors_and_offsets_preset(Control.PRESET_TOP_LEFT, Control.PRESET_MODE_MINSIZE, 3 * k)
	var at := Vector2(_bar_x(), 3 * k)
	# v0.2.3 polish: a narrow window (320 art px wide at 320x568 and 393x852) has no room for the bar beside the clock
	# card (146 + ~258 art px): it goes under the card at the left edge instead. Desktop sizes never take this branch.
	var vw := 1.0e9                      # (no size yet, outside the tree in a test: the desktop rule)
	if root != null and root.size.x > 0.0:
		vw = root.size.x
	elif is_inside_tree() and get_viewport().get_visible_rect().size.x > 0.0:
		vw = get_viewport().get_visible_rect().size.x     # (a headless 0x0 window keeps the desktop rule)
	if vw < 320.0:
		vw = 1.0e9                       # below the smallest supported window (320): a test window, the desktop rule
	if at.x + _res_bar.size.x > vw - 2 * k:
		var cr := _card_rect()
		at = Vector2(minf(4.0 * k, maxf(0.0, vw - _res_bar.size.x)), (cr.end.y + 2 * k) if cr.size.y > 0 else 3.0 * k)
	_res_bar.position = at

## Lane first-hour: the clock card changed its width (ui/survival_hud.gd _bar_follow): keep the bar off it now.
func follow_card() -> void:
	if _res_bar != null and _res_bar.is_visible_in_tree() and absf(_res_bar.position.x - _bar_x()) > 0.5:
		_fit_bar()

func _card_rect() -> Rect2:
	var p := get_parent()
	var sv = p.get("hud_survival") if p != null else null
	if sv != null and is_instance_valid(sv) and sv.has_method("card_rect"):
		return sv.card_rect()
	return Rect2()

## The bar's left edge in screen px: BAR_X art, or 4 art past the survival HUD's clock card if that is wider (storm
## warnings widen it). Duck-typed: worlds without the survival HUD use BAR_X.
func _bar_x() -> float:
	var k := GameTheme.ui_scale
	var x := float(BAR_X * k)
	var p := get_parent()
	var sv = p.get("hud_survival") if p != null else null
	if sv != null and is_instance_valid(sv) and sv.has_method("card_rect"):
		var r: Rect2 = sv.card_rect()
		if r.size.x > 0:
			x = maxf(x, r.end.x + 4 * k)
	return x

## Lane v021-topbar: row 2. Wage jobs on: "408 people · 257 working · 51 looking · 100 home" (hover: what each group
## is), "Approval 75" (citizens on, families formed; hover: families + public / family stores), storage as a thin fill
## bar + "58k / 82k" (hover: exact numbers + the stores split), "FULL" / "Hungry 80%" in red. Jobs off: the colonists /
## storage line as before. Texts recomputed at most every CIT_POLL_MS. True when the bar must re-fit.
func _refresh_people(sim, c) -> bool:
	var jobs := UiApi.jobs_on(sim)          # lane v021-J4: wage jobs on = the people chip in place of the idle counts
	var now := Time.get_ticks_msec()
	var poll := now >= _cit_next
	var fit := false
	if jobs:
		var t := _people_text(sim, c)
		_warn(res_label, false)
		fit = _set_text(res_label, t) or fit
		var tip := people_tip(people)
		if res_label.tooltip_text != tip:
			res_label.tooltip_text = tip
	else:
		var day := day_parts(c)                # every refresh, as before (one walk of the agents)
		var ip := Vector2i(day[0], day[1])
		var t := status_text(c, ip, "", day)
		_warn(res_label, SurvivalHud.goods_room(c) <= 0)
		if res_label.text != t:
			fit = res_label.text.length() != t.length() or fit
			res_label.text = t
			var tip := idle_tip(ip)            # lane fix-screens: who the counts are, on change only
			if res_label.tooltip_text != tip:
				res_label.tooltip_text = tip
	_sync_res_tip()
	if poll:
		_cit_next = now + CIT_POLL_MS
		var on := UiApi.on(sim)
		var fams := UiApi.family_ids(sim).size() if on else 0
		var stores := cit_text(sim) if on else ""
		var appr := ("Approval %d" % UiApi.approval(sim)) if fams > 0 else ""
		fit = _show(cit_label, appr != "") or fit
		fit = _set_text(cit_label, appr) or fit
		_set_tip(cit_label, stores)
		fit = _show(_store_bar, jobs) or fit
		fit = _show(_store_label, jobs) or fit
		var alert := ""
		if jobs:
			var tot: int = c.stock_total()
			var cap: int = maxi(1, c.capacity())
			if _store_bar.max_value != cap:
				_store_bar.max_value = cap
			if _store_bar.value != tot:
				_store_bar.value = tot
			fit = _set_text(_store_label, "%s / %s" % [EconUi.short(tot), EconUi.short(cap)]) or fit
			var st := "Storage %s / %s" % [EconUi.num(tot), EconUi.num(cap)]
			var held := SurvivalHud.storage_held(c)   # lane play-fix: why it is full below the capacity
			if held != "":
				st += " (%s)" % held
			if stores != "":
				st += "\n" + stores.replace("   ", "\n")
			_set_tip(_store_label, st)
			_set_tip(_store_bar, st)
			alert = SurvivalHud.storage_word(c, SurvivalHud.goods_room(c))
			if c.productivity() < 100:
				alert = (alert + "  " if alert != "" else "") + "Hungry %d%%" % c.productivity()
		fit = _show(_alert_label, alert != "") or fit
		fit = _set_text(_alert_label, alert) or fit
		fit = _show(_info_row, cit_label.visible or _store_bar.visible or _alert_label.visible) or fit
	return fit

static func _set_text(l: Label, t: String) -> bool:
	if l.text == t:
		return false
	var grow := l.text.length() != t.length()
	l.text = t
	return grow

static func _show(c: Control, on: bool) -> bool:
	if c.visible == on:
		return false
	c.visible = on
	return true

static func _set_tip(c: Control, t: String) -> void:
	if c.tooltip_text != t:
		c.tooltip_text = t
	var f := Control.MOUSE_FILTER_PASS if t != "" else Control.MOUSE_FILTER_IGNORE
	if c.mouse_filter != f:
		c.mouse_filter = f

## Lane v021-topbar: the ticker's poll (every TICK_POLL_MS). Shortages pin (a basic good held before, now at 0; food when the
## edible goods won't feed everyone a meal), the rest of the seen goods scroll, then the exchange's largest listed
## companies (exchange open only; read-only field reads, no sim call that builds anything). The strip re-renders only
## when something it shows changed. True when the bar must re-fit (the pins changed).
func _refresh_ticker(sim, c) -> bool:
	var pins: Array = []
	var edible := 0
	for r in Defs.FOOD_EAT_ORDER:
		edible += int(_shown[r])
	var pop: int = c.population()
	for r in Defs.RES_COUNT:
		if not _res_seen[r]:
			continue
		var low := false
		if r == Defs.Res.FOOD:
			low = edible == 0 or edible < pop
		elif r < BASIC_RES:
			low = _res_had[r] != 0 and int(_shown[r]) == 0   # held once, now gone (not "0 planks" at landing)
		if low:
			pins.append(r)
	var changed := false
	var fit := false
	if pins != pinned:
		pinned = pins
		fit = true
		_pin_box.visible = not pins.is_empty()
		for i in PIN_MAX:
			var pc: Array = _pins[i]
			pc[0].visible = i < pins.size()
			if i < pins.size():
				pc[1].texture = Inventory.good_icon(pins[i])
		_pin_more.visible = pins.size() > PIN_MAX
		_pin_more.text = "+%d" % (pins.size() - PIN_MAX)
	var tip := ""
	for r in pins:
		tip += _pin_tip(r) + "\n"
		if r == Defs.Res.STONE and stone_text(c) != "":
			tip += stone_text(c) + "\n"
	if _tick_row.tooltip_text != tip + TICK_TIP:
		_tick_row.tooltip_text = tip + TICK_TIP
	for i in mini(pins.size(), PIN_MAX):
		var r: int = pins[i]
		_set_text(_pins[i][2], EconUi.short(edible if r == Defs.Res.FOOD else int(_shown[r])))
	var shown_ids: Array = []
	for r in Defs.RES_COUNT:
		var it: Array = _tick_items[r]
		var on: bool = _res_seen[r] and not pins.has(r)
		if it[0].visible != on:
			it[0].visible = on
			changed = true
		if on:
			shown_ids.append(r)
			var t := EconUi.short(int(_shown[r]))
			if it[1].text != t:
				it[1].text = t
				changed = true
			var a := 1.0 if int(_shown[r]) > 0 else 0.55
			if it[0].modulate.a != a:
				it[0].modulate.a = a
				changed = true
	tick_shown = shown_ids
	var q := _quotes(sim)
	if q != tick_quotes:
		tick_quotes = q
		changed = true
		for i in TICK_STOCKS:
			var st: Array = _tick_stocks[i]
			st[0].visible = i < q.size()
			if i < q.size():
				var e: Array = q[i]
				st[1].text = "%s %s" % [e[0], EconUi.money_short({}, int(e[1]))]
				st[2].set_dir(signi(int(e[1]) - int(e[2])))
	if changed:
		_tick_dirty = 2
	return fit

func _pin_tip(r: int) -> String:
	var nm := String(Defs.RES_NAMES[r]).capitalize()
	if r == Defs.Res.FOOD:
		return "Food is short: the stores hold less than a meal for everyone. Farms and foragers bring more."
	return "%s: none left in the public stores." % nm

## [sym, price, previous close] of the TICK_STOCKS largest listed companies (market cap), [] while the exchange is
## closed. Plain field reads of sim/econ/exchange.gd.
func _quotes(sim) -> Array:
	var col = Contract.colony(sim)
	if col == null or not "econ" in col or col.econ == null:
		return []
	var ex = col.econ.exchange
	if ex == null or not ex.open():
		return []
	var ids: PackedInt32Array = ex.listed_ids()
	var rows: Array = []
	for fid in ids:
		rows.append([int(ex.px[fid]) * int(ex.sh[fid]), fid])
	rows.sort_custom(func(x, y): return x[0] > y[0] or (x[0] == y[0] and x[1] < y[1]))
	var out: Array = []
	for i in mini(rows.size(), TICK_STOCKS):
		var fid: int = rows[i][1]
		out.append([String(ex.sym[fid]), int(ex.px[fid]), int(ex.pxc[fid])])
	return out

func _hover_ticker(on: bool) -> void:
	_tick_hover = on
	var v := _tick_view
	if on and v.scrolls() and not v.stops.is_empty():
		v.rest_at(v.stop_i, TICK_HOLD)
	elif not on and not grid_open():
		v.hold = 0.0

## Click on the ticker: the full grid drops under the bar (or folds away).
func _on_tick_input(e: InputEvent) -> void:
	if e is InputEventMouseButton and e.pressed and e.button_index == MOUSE_BUTTON_LEFT:
		toggle_grid()
		_tick_row.accept_event()

func toggle_grid(on := not grid_open()) -> void:
	if _grid.visible == on:
		return
	_grid.visible = on
	_fit_bar()

func grid_open() -> bool:
	return _grid != null and _grid.visible

func _input(e: InputEvent) -> void:
	if grid_open() and e is InputEventKey and e.pressed and not e.echo and e.keycode == KEY_ESCAPE:
		toggle_grid(false)
		get_viewport().set_input_as_handled()

## The live window sits on the ticker row's slot; it shows only while the bar does.
func _place_ticker() -> void:
	if _tick_view == null:
		return
	var r := _tick_slot.get_global_rect()
	_tick_view.position = r.position
	var changed := _tick_view.size.x != r.size.x
	_tick_view.size = r.size
	if changed and _tick_view.scrolls() and not _tick_view.stops.is_empty():
		if _tick_view.hold > 0.0 or _tick_hover or grid_open():
			_tick_view.rest_at(_tick_view.stop_i, TICK_HOLD)
	_tick_view.fade_px = float(TICK_FADE * GameTheme.ui_scale)
	_tick_view.visible = _res_bar.is_visible_in_tree() and r.size.x > 0.0
	_tick_view.queue_redraw()

## Re-measure + re-render the strip (on a change only), then scroll: one redraw per whole pixel moved.
func _process_ticker(delta: float) -> void:
	if _tick_view == null:
		return
	if _tick_dirty > 0:
		_tick_dirty -= 1
		_tick_strip.reset_size()
		var sz := _tick_strip.get_combined_minimum_size()
		var gap := float(GameTheme.px(TICK_GAP))
		_tick_view.content_w = sz.x
		_tick_view.loop_w = sz.x + gap
		_tick_view.tex_h = sz.y
		var vs := Vector2i(maxi(1, ceili(sz.x + gap)), maxi(1, ceili(sz.y)))
		if _tick_vp.size != vs:
			_tick_vp.size = vs
		if _tick_slot.custom_minimum_size.y != sz.y:
			_tick_slot.custom_minimum_size.y = sz.y
		if _tick_view.off >= _tick_view.loop_w:
			_tick_view.off = 0.0
		_tick_stops(gap)
		_tick_vp.render_target_update_mode = SubViewport.UPDATE_ONCE
		tick_renders += 1
		_tick_view.queue_redraw()
	if tick_paused() or not _tick_view.scrolls():
		return
	var v := _tick_view
	if v.hold > 0.0:                     # v023-topbar: resting with whole goods only
		v.hold -= delta
		if v.hold > 0.0:
			return
		v.hold = 0.0
		v.queue_redraw()                 # moving again
	var nxt := v.off + TICK_SPEED_MOVE * GameTheme.ui_scale * delta
	if not v.stops.is_empty() and nxt >= v.next_stop():
		v.rest_at((v.stop_i + 1) % v.stops.size(), TICK_HOLD)
		v.drawn = floorf(v.off)
		return
	v.off = fmod(nxt, maxf(1.0, v.loop_w))
	var o := floorf(_tick_view.off)
	if o != _tick_view.drawn:
		_tick_view.drawn = o
		_tick_view.queue_redraw()

## v023-topbar: the strip's stops (each good's left edge, the strip's HBox layout: min widths + the gap) for the
## stepped scroll. Counts that change while the ticker rests put it back flush on the good it rested on.
func _tick_stops(gap: float) -> void:
	var v := _tick_view
	var st := PackedFloat32Array()
	var x := 0.0
	for c in _tick_strip.get_children():
		if c is Control and (c as Control).visible:
			st.append(x)
			x += (c as Control).get_combined_minimum_size().x + gap
	v.stops = st
	v.gap = gap
	if st.is_empty() or not v.scrolls():
		v.hold = 0.0
		v.stop_i = 0
		return
	var i := 0
	for j in st.size():
		if st[j] <= v.off + 0.5:
			i = j
	if v.hold > 0.0:
		v.rest_at(i, v.hold)
	elif _tick_hover or grid_open():
		v.rest_at(i, TICK_HOLD)
	else:
		v.stop_i = i

## v021-fixup: the ticker window's material: premultiplied alpha like before, times a 0..1 ramp over `fade` px at
## both ends of the `width` px window (local x from the vertex stage). fade 0 = no ramp.
static func _tick_fade_shader() -> Shader:
	var sh := Shader.new()
	sh.code = """shader_type canvas_item;
render_mode blend_premul_alpha;
uniform float width = 1.0;
uniform float fade = 0.0;
varying float lx;
void vertex() {
	lx = VERTEX.x;
}
void fragment() {
	if (fade > 0.0) {
		COLOR *= clamp(lx / fade, 0.0, 1.0) * clamp((width - lx) / fade, 0.0, 1.0);
	}
}
"""
	return sh

## v021-fixup: a world was just attached (load, new game, multiplayer join): the next refresh() re-reads the ticker
## at once instead of waiting out TICK_POLL_MS (the row sat blank for up to ~0.75 s after a join).
func poll_now() -> void:
	_tick_next = 0

## Hover, an open grid or a hidden bar hold the scroll still.
func tick_paused() -> bool:
	return _tick_hover or grid_open() or not _tick_view.visible

## WARN colour on/off, touched only on a change (an override change re-themes the label and its
## container: a relayout + redraw every refresh, which also re-rendered the cache 4x a second).
## Lane pub-priv-hud: citizens on, the depot holds public goods and families' goods and the government only ever
## gets the public share (Colony.withdraw). So each count is the public share in brass (OwnMarks.PUBLIC_TEXT,
## the public word on parchment, the bar's face; the Trade screen's Have does the same) and the chip's tooltip names both shares
## ("Logs: 2 public, yours to take" + "Families hold 10 more: theirs, the government can't use them."). No new
## nodes: a colour override and the chip's tooltip. Citizens off: plain count, tooltip = the good's name, as before.
## `used`: who took it so far (stone), a line of its own.
func _res_pub_mark(r: int, on: bool, n: int, pub: int, used := "") -> void:
	var l: Label = _res_counts[r]
	if l.has_theme_color_override("font_color") != on:
		if on:
			l.add_theme_color_override("font_color", OwnMarks.PUBLIC_TEXT)
		else:
			l.remove_theme_color_override("font_color")
		mark_dirty()
	var tip := String(Defs.RES_NAMES[r]).capitalize()
	if on:
		tip += ": %d public, yours to take" % pub
		if n > pub:
			tip += "\nFamilies hold %d more: theirs, the government can't use them." % (n - pub)
	if used != "":
		tip += "\n" + used
	var chip: Control = _res_chips[r]
	if chip.tooltip_text != tip:
		chip.tooltip_text = tip

## The live workshops that turn stone into something else (sim/defs.gd; tests/test_qa_rows.gd holds this list to the
## tables).
const STONE_USERS := ["mason", "kiln", "cement_works", "glassworks"]

## Who used up the stone (qa-1223 row 23: it stood at a red 0 for half an hour and nothing said why). The sim counts what
## each good's one maker made (Colony.produced), and a recipe never changes, so the stone that went in is exact. What
## building sites and roads took is not counted anywhere: the last line only names them. Open sites that wait for stone
## now come first, by name (roads and walls are paid when they are placed, so they never wait). "" = nobody used or needs any.
static func stone_text(c) -> String:
	var wait := SurvivalHud.waiting_text(c, Defs.Res.STONE)
	var out := ""
	for k: String in STONE_USERS:
		var d: Dictionary = Defs.bdef(k)
		var rc: Dictionary = d.recipe if d.has("recipe") else {"in_n": int(d.craft.ins[0][1]), "out": d.craft.out, "out_n": d.craft.out_n}
		var made := int(c.produced[int(rc.out)])
		if made > 0:
			out += "The %s has turned %d stone into %s.\n" % [String(d.name).to_lower(), made * int(rc.in_n) / int(rc.out_n), Defs.amount(made, int(rc.out))]
	if out != "":
		out += "Building, roads and walls use stone too."
	return wait + ("\n" if wait != "" and out != "" else "") + out

static func _warn(l: Label, on: bool) -> void:
	if l.has_theme_color_override("font_color") == on:
		return
	if on:
		l.add_theme_color_override("font_color", WARN)
	else:
		l.remove_theme_color_override("font_color")

## "6 families   Public stores 150   Family stores 203   Approval 75" (stores = sums over every good in the depots;
## "" with citizens off). Lane land-card: the row used to read "Public 360  Families 0  Approval 60" at landing, which
## looked like a count of families; it was the families' own share of the stock, 0 because the landing party's
## supplies all go into the public store (host_colony._land deposits them to owner 0) while its 6 families already
## exist. Every number now names what it counts. No families (none formed yet, or all gone): "No families" and
## the public stores only; approval is left out, since with nobody to ask it is only the starting value.
## `compact` (a narrow line: "6 fam.  Public 150  Family 203  Appr. 75"); the top bar uses the full form as the approval hover.
static func cit_text(sim, compact := false) -> String:
	if not UiApi.on(sim):
		return ""
	var pub := 0
	var fam := 0
	for row in UiApi.stock_rows(sim):
		pub += int(row[1])
		fam += int(row[2])
	var n: int = UiApi.family_ids(sim).size()
	if n == 0:
		return ("No families  Public %d" if compact else "No families   Public stores %d") % pub
	if compact:
		return "%d fam.  Public %d  Family %d  Appr. %d" % [n, pub, fam, UiApi.approval(sim)]
	return "%d %s   Public stores %d   Family stores %d   Approval %d" % [n, "family" if n == 1 else "families", pub,
		fam, UiApi.approval(sim)]

## lane fix-screens (qa-fun #5): who the HUD's old "(N idle)" really counted. Citizens off: Vector2i(idle, -1), the
## old count (jobless, no order: they really stand idle). Citizens on, most of those people were not idle: family
## members their family's review left on Job.NONE "rest" (choices.gd "rests: needs met"; the People screen's
## "resting"), family members gathering / building / on a bounty for their family were busy. So: Vector2i(
## unassigned, resting) where unassigned = works crew with no job and nothing to do (the crew roster's "Idle": the
## only people Add crew can place) + anyone holding after your order; resting = family members on Job.NONE, or on a
## family job with no building, no task and no area (lane fs-fix-ui item 4: they stood idle under "all working").
static func idle_parts(c) -> Vector2i:
	var p := day_parts(c)
	return Vector2i(p[0], p[1])

## playfix-1222: idle_parts and everybody else who is not working (they stood under "all working"), each person in one
## group: [unassigned, resting, asleep (or in shelter from a storm), hurt, children]. Citizens off: [idle, -1, 0, 0, 0].
## Read-only: one walk of c.agents (as orders.idle_count).
static func day_parts(c) -> PackedInt32Array:
	var ord = c.orders
	if not ("cit_host" in c) or c.cit_host == null:
		return PackedInt32Array([ord.idle_count(c) if ord != null else c.idle_count(), -1, 0, 0, 0])
	var unas := 0
	var rest := 0
	var bed := 0
	var hurt := 0
	var kids := 0
	for a in c.agents:
		if a.get("down", 0):
			hurt += 1                            # a hurt child too: the same number as "3 colonists are hurt"
			continue
		if not Orders.can_work(a, c):
			kids += 1                            # children (as idle_count)
			continue
		var tk := String(a.task.get("k", ""))
		if tk == "shelter":                      # night or a storm: gone inside (Colony._tick_agent)
			bed += 1
			continue
		var o = ord.by_agent.get(int(a.id)) if ord != null else null
		if o != null:
			if String(o.k) == "hold":
				unas += 1                        # waiting where you sent them
			continue
		if int(a.b) != 0:
			continue
		var taskless: bool = tk == "" and int(a.task.get("ar", 0)) == 0
		if int(a.get("gov", 0)) == 1:
			if taskless:
				unas += 1
		elif int(a.get("job", 0)) == DC.Job.NONE or taskless:
			rest += 1                            # lane fs-fix-ui (item 4): a family job with nothing to do is not work
	return PackedInt32Array([unas, rest, bed, hurt, kids])

## The status line's colonist part: "People 20 (14 idle)" (citizens off), "People 20 (2 unassigned, 8 resting)",
## "People 20 (16 asleep, 4 children)": zero parts left out, "(all working)" when nobody is left. `day` = day_parts(c)
## when the caller has it.
## Lane simp-a (review item 6): "People", the one population word; the Economy's People plaque reads the same count
## (ui/econ/econ_ui.gd people_count).
static func colonists_text(c, ip: Vector2i, day := PackedInt32Array()) -> String:
	if ip.y < 0:
		return "People %d (%d idle)" % [c.population(), ip.x]
	if day.size() < 5:
		day = day_parts(c)
	var words := ["%d unassigned" % ip.x, "%d resting" % ip.y,
		("%d in shelter" if "storm_now" in c and c.storm_now else "%d asleep") % day[2], "%d hurt" % day[3],
		"%d child%s" % [day[4], "" if day[4] == 1 else "ren"]]
	var n := [ip.x, ip.y, day[2], day[3], day[4]]
	var parts: Array = []
	for i in n.size():
		if n[i] > 0:
			parts.append(words[i])
	var out := "People %d (%s)" % [c.population(), "all working" if parts.is_empty() else ", ".join(parts)]
	if out.length() > PEOPLE_LINE:               # too wide for the bar: the last group on a line of its own
		out = out.left(out.rfind(", ") + 1) + "\n" + out.substr(out.rfind(", ") + 2)
	return out

## Lane ui-follow: the Colonists line's hover stays off while a full screen is up (a bar menu, the overview, the map,
## the pause menu): it hung over People / Government when the screen opened under a still mouse. Opening one hides
## the shown tooltip at once (hiding its control cancels it, Viewport._gui_hide_control) and stops new ones.
func _sync_res_tip() -> void:
	var off := res_label.tooltip_text == "" or screen_up()
	var f := Control.MOUSE_FILTER_IGNORE if off else Control.MOUSE_FILTER_PASS
	if res_label.mouse_filter == f:
		return
	res_label.mouse_filter = f
	if off and res_label.visible:
		res_label.visible = false
		res_label.visible = true

## A full screen is open over the game: a bar menu (People, Government, Tech ...), the overview, the map or the
## pause menu. Duck-typed on the parent (main); false without one (tests).
func screen_up() -> bool:
	var m = get_parent()
	if m == null:
		return false
	var menus = m.get("menus")
	if menus != null and menus.open_slot() >= 0:
		return true
	var ov = m.get("overview")
	if ov != null and ov.is_open():
		return true
	if _map != null and _map.visible:
		return true
	var h = m.get("hud")
	return h != null and h.has_method("menu_open") and h.menu_open()

## The status line's hover (citizens on; "" off). Built only when the line changes.
## Lane simp-b (review item 3: "idle" must say who counts, and agree with Add crew): citizens off, the idle count's
## hover says who it is (orders.idle_count) and how to put them to work; on, unassigned names the crew members Add
## crew can send (ui/bldg_crew.gd add_pick: no order of yours) apart from the ones waiting on your order.
static func idle_tip(ip: Vector2i) -> String:
	if ip.y < 0:
		return ("Idle: %d. Grown colonists with no job and no order from you. They haul and build on their own;"
			+ " give them a job with + on a building.") % ip.x
	return ("Unassigned: %d. Crew with no job, or waiting where you sent them. Add crew on a public building sends"
		+ " the nearest crew member you haven't sent somewhere (or hires one more).\nResting: %d. Family members whose"
		+ " family has no work for them right now; their family's review sets them to work (People, 4).\nAt night"
		+ " and in a storm they go inside. Children do not work.\nEveryone else is"
		+ " working: at a building, gathering or building for their family, or in the crew.") % [ip.x, ip.y]

## Lane v021-J4 (plan F2), wage jobs on: "124 people: 61 working · 18 at school · 9 looking for work · 36 home/kids"
## (UiApi.people_parts; the four parts sum to the people). `compact` (lane v021-topbar: the top bar's people row):
## "124 people · 61 working · 18 school · 9 looking · 36 home", the school part left out at 0; over PEOPLE_LINE chars
## (wider than the bar) it breaks after "working" (or "school") onto a second line.
static func people_text(p: PackedInt32Array, compact := false) -> String:
	if p.size() < 5:
		return ""
	if compact:
		var parts: Array = ["%d people" % p[0], "%d working" % p[1]]
		if p[2] > 0:
			parts.append("%d school" % p[2])
		parts.append("%d looking" % p[3])
		parts.append("%d home" % p[4])
		var one := " · ".join(parts)
		if one.length() <= PEOPLE_LINE:
			return one
		var cut := 3 if p[2] > 0 else 2       # too wide for the bar: two lines, people / working (/ school) first
		return " · ".join(parts.slice(0, cut)) + "\n" + " · ".join(parts.slice(cut))
	return "%d people: %d working · %d at school · %d looking for work · %d home/kids" % [p[0], p[1], p[2], p[3], p[4]]

## The people chip's hover: what each group is.
static func people_tip(p: PackedInt32Array) -> String:
	if p.size() < 5:
		return ""
	return ("Working: %d. Hired at a building for a wage, working for their own family, or in the crew.\n"
		+ "At school: %d. Children and adults with a seat at a school or university.\n"
		+ "Looking for work: %d. Adults with no job right now; they take an opening that pays and that they qualify for,"
		+ " and Add crew on a public building can hire one onto the crew.\n"
		+ "Home/kids: %d. Children not at school, elders with no job, and the hurt.") % [p[1], p[2], p[3], p[4]]

## The people row's text, recomputed every CIT_POLL_MS (one walk of the agents).
func _people_text(sim, _c) -> String:
	var now := Time.get_ticks_msec()
	if _people_t != "" and now < _people_next:
		return _people_t
	_people_next = now + CIT_POLL_MS
	people = UiApi.people_parts(sim)
	_people_t = people_text(people, true)
	return _people_t

## `who` (lane v021-J4): the people chip in place of the Colonists part (wage jobs on; "" = the Colonists part).
## Lane v021-topbar: two lines (colonists / storage + alerts) so it fits the slim bar.
static func status_text(c, ip := Vector2i(-1, -1), who := "", day := PackedInt32Array()) -> String:
	if who == "" and ip == Vector2i(-1, -1):
		ip = idle_parts(c)
	var t := "%s\nStorage %s/%s" % [who if who != "" else colonists_text(c, ip, day), EconUi.short(c.stock_total()), EconUi.short(c.capacity())]
	var room := SurvivalHud.goods_room(c)      # lane play-fix: the banner's own rule, and the count adds up
	var word := SurvivalHud.storage_word(c, room)
	if word == "FULL":
		var held := SurvivalHud.storage_held(c)
		t += "  FULL" + (" (%s)" % held if held != "" else "")
	elif word != "":
		t += "  %s: room for %d" % [word, room]
	if c.productivity() < 100:
		t += "   Hungry: work %d%%" % c.productivity()
	return t

func _build_panel() -> void:
	panel = PanelContainer.new()
	panel.theme_type_variation = &"GamePanel"
	panel.visible = false
	GameTheme.set_min(panel, Vector2(125, 0))
	root.add_child(panel)
	var v := VBoxContainer.new()
	GameTheme.set_sep(v, 2)                      # 2, not 3: the tallest stage 3 panel fits above the pack box at 360 art px
	panel.add_child(v)
	var head := HBoxContainer.new()              # title + a small close button (saves the panel a row)
	GameTheme.set_sep(head, 2)                   # 2 and TITLE_MIN: the card can stand beside the bar (181 art px)
	v.add_child(head)
	_title = _label(head, 18)
	_title.theme_type_variation = &"PanelTitle"
	GameTheme.set_font(_title, 2)
	_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_wrap(_title, TITLE_MIN)
	var x := _button(head, "x")
	x.tooltip_text = "Close (Esc)"
	x.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	x.pressed.connect(func(): close_pressed.emit())
	_alert = _label(v, 13)
	_alert.name = "UnreachableLine"
	_alert.add_theme_color_override("font_color", ALERT_RED)
	_alert.visible = false
	_wrap(_alert)
	_alert_fix = _button(v, "Place dock")
	_alert_fix.name = "PlaceDockButton"
	_alert_fix.tooltip_text = "Put a dock in your hand: place it at home on water that reaches this coast"
	_alert_fix.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	_alert_fix.visible = false
	_alert_fix.pressed.connect(func(): place_pressed.emit("dock"))
	_why = _label(v, 13)                         # small-9: outside the scrolling parts, so it always shows whole
	_why.name = "WhyLine"
	_why.visible = false
	_wrap(_why)
	_mid_box = ScrollContainer.new()             # panel-1222: everything between the title and the action buttons
	_mid_box.name = "MidBox"
	_mid_box.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_mid_box.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	v.add_child(_mid_box)
	_mid = VBoxContainer.new()
	_mid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	GameTheme.set_sep(_mid, 2)
	_mid_box.add_child(_mid)
	_info_box = ScrollContainer.new()            # passes its text's height through until the panel is too tall (_fit_info)
	_info_box.name = "InfoBox"
	_info_box.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_info_box.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_mid.add_child(_info_box)
	_info = _label(_info_box, 13)
	_info.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_wrap(_info)
	_workers_row = HBoxContainer.new()
	_mid.add_child(_workers_row)
	_label(_workers_row, 15).text = "Workers "
	_button(_workers_row, " - ").pressed.connect(func(): workers_delta.emit(-1))
	_workers_label = _label(_workers_row, 15)
	_button(_workers_row, " + ").pressed.connect(func(): workers_delta.emit(1))
	auto = AutomationPanel.new()
	_mid.add_child(auto)
	auto.command.connect(func(cmd: Dictionary): command.emit(cmd))
	levels = LevelsPanel.new()
	_mid.add_child(levels)
	levels.acts.reparent(v, false)               # Upgrade / Cancel and their red lines stay below the scrolling part
	levels.badge.pressed.connect(func(): _to_levels = levels.visible)
	_title.get_parent().add_child(levels.badge)   # v0.2.4 LV-D: the "L2" chip before the name folds the section
	_title.get_parent().move_child(levels.badge, 0)
	levels.command.connect(func(cmd: Dictionary): command.emit(cmd))
	charter = CharterPanel.new()
	v.add_child(charter)
	charter.command.connect(func(cmd: Dictionary): command.emit(cmd))
	charter.changed.connect(_charter_changed)
	ports_row = LinesPanel.hook(self, _mid)
	pad_row = PadPanel.hook(self, _mid)
	_mid.move_child(pad_row, 0)     # a launch pad: its rocket comes first, above the crew and automation (space-test)
	rent_store = _button(v, "Rent out spare space")
	rent_store.name = "RentStore"
	rent_store.visible = false
	rent_store.pressed.connect(func(): command.emit({"type": "cit_store", "tick": _rent_tick, "id": _rent_id,
		"on": not _rent_on}))
	_upgrade = _button(v, "Upgrade")
	_upgrade.name = "BridgeUpgrade"
	_upgrade.visible = false
	_upgrade.pressed.connect(func(): command.emit(Commands.bridge_upgrade(int(_upgrade_sim.tick), _upgrade_id)))
	_cancel = _button(v, "Cancel construction (refund)")
	_cancel.pressed.connect(func(): cancel_pressed.emit())
	_hint = _label(v, 12)
	_hint.modulate = Color(1, 1, 1, 0.75)
	_wrap(_hint)
	panel.set_anchors_preset(Control.PRESET_TOP_RIGHT)
	panel.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	panel.grow_vertical = Control.GROW_DIRECTION_END
	panel.resized.connect(_place_panel)
	# lane v021-charter: re-place on a content change too, not only on the 4x/s refresh. The panel's offsets keep its
	# last size, so content that got SHORTER (the charter's long explanation swapped for "Sign it now?") left it tall and
	# narrow (narrowed beside the bottom cluster) until the next refresh re-placed it short and wide: "Sign it" jumped
	# ~85 px under the cursor. Fires on change only (deferred to the end of the frame, before it draws).
	panel.minimum_size_changed.connect(_place_panel)

## A long panel line wraps at the panel's width (set by its widest control, at least PANEL_WRAP art px)
## instead of widening the panel: the hint alone made it ~240 art px wide, into the resource bar's column.
func _wrap(l: Label, w: int = PANEL_WRAP) -> void:
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	GameTheme.set_min(l, Vector2(w, 0))

## nits-3: the panel's title: it wraps between words only, so it is at least as wide as its longest word at its double
## size (it read "(constructio / n site)").
func _set_title(s: String) -> void:
	if _title.text == s:
		return
	_title.text = s
	var w := TITLE_MIN
	for word in s.split(" ", false):
		w = maxi(w, 2 * ceili(PixelFont.text_width(word)) + 2)
	GameTheme.set_min(_title, Vector2(w, 0))

## Right edge, top-aligned under the resource bar / minimap where it would overlap them, kept above the
## bottom cluster (hotbar, pack box, health bar) where it would overlap that. Acts on change only.
var planet_end := -1.0   # SPACE: bottom of the planet button under the minimap (screen px, main sets it), -1 = none

func _place_panel() -> void:
	if panel == null or not panel.visible:
		return
	var sz := panel.get_combined_minimum_size()
	# as wide as the column right of the resource bar allows (fewer wrapped lines), never past PANEL_MAX
	var room := floorf(root.size.x - GameTheme.px(7) - _res_bar.get_global_rect().end.x)
	sz.x = maxf(sz.x, minf(room, GameTheme.px(PANEL_MAX)))
	var mm_on := _extra != null and _extra.is_visible_in_tree()   # the extra cached control is main's minimap (top-right)
	var bar := menu_bar_rect()
	if mm_on and bar.has_area():
		# Under the minimap the column is shorter (QA run 1 V-12): never wider than the space right of the menu
		# bar, so even a panel too tall to clear the pack box keeps off the bar.
		sz.x = maxf(panel.get_combined_minimum_size().x, minf(sz.x, floorf(root.size.x - GameTheme.px(7) - bar.end.x)))
	# The right column, top down: minimap (when shown), the speed/zoom badge's line, the panel. The badge used to
	# move left of the panel, where it floated over the world under the resource bar.
	var tops: Array = [_res_bar.get_global_rect()] + badge_rects()
	if mm_on:
		tops.append(_extra.get_global_rect())
	var cluster := _hotbar_rect()
	var p := panel_spot(root.size, sz, tops, cluster)
	if bar.has_area() and Rect2(p, sz).intersects(cluster) and Rect2(p, sz).intersects(bar):
		p = panel_spot(root.size, sz, tops, bar)   # can't clear the whole bottom cluster: keep off the menu bar at least
	if cluster.has_area() and Rect2(p, sz).intersects(cluster):
		# lane fix-screens (QA sb2560 19): too tall to sit above the bottom cluster, it covered the pack bar's right
		# end. Narrow it to the room right of the cluster when its minimum width allows, so it sits beside the bar.
		var w := floorf(root.size.x - GameTheme.px(5) - cluster.end.x - GameTheme.px(2)) - 1.0
		if w < sz.x and w >= panel.get_combined_minimum_size().x:
			sz.x = w
			p = panel_spot(root.size, sz, tops, cluster)
	if _fit_info(p.x, sz, tops):
		sz.y = panel.get_combined_minimum_size().y
		p = panel_spot(root.size, sz, tops, cluster)
	var off := Vector4(p.x - root.size.x, p.y, p.x + sz.x - root.size.x, p.y + sz.y)
	if Vector4(panel.offset_left, panel.offset_top, panel.offset_right, panel.offset_bottom) == off:
		if not panel.size.is_equal_approx(sz):   # panel-1222: the right place, but still its older, taller size
			panel.size = sz
		return
	panel.offset_left = off.x
	panel.offset_top = off.y
	panel.offset_right = off.z
	panel.offset_bottom = off.w

## Lane lv-port-2: a panel taller than the room under the badge's line used to ride up over the badge (a machine shop
## its workers can't reach: two red lines more). Its details scroll instead, by just what is too tall; the title, the
## red line and every button stay. Fits again = the plain full text. True = the panel's height changed.
func _fit_info(x: float, sz: Vector2, tops: Array) -> bool:
	var top := GameTheme.px(3)
	for t: Rect2 in tops:
		if t.has_area() and x < t.end.x and x + sz.x > t.position.x:
			top = maxf(top, t.end.y + GameTheme.px(2))
	var full := _info.get_combined_minimum_size().y
	var on := _info_box.vertical_scroll_mode != ScrollContainer.SCROLL_MODE_DISABLED
	var info_now := _info_box.get_combined_minimum_size().y
	var mid_full := _mid.get_combined_minimum_size().y
	var pinned := panel.get_combined_minimum_size().y - _mid_box.get_combined_minimum_size().y   # title, red lines, action buttons
	var rest := pinned + mid_full - info_now
	var room := floorf(root.size.y - GameTheme.px(2) - top - rest)
	# Over the hotbar / pack box the room ends above it (an unpowered shop its workers can't reach, with a fire, covered
	# the pack box by 14 px at 1920x1080). Not when even the shortest details can't clear it (the minimap showing).
	var bottom := _hotbar_rect()
	var gap := GameTheme.px(2)
	var tight := false                   # over the bar, and the details alone can't clear it
	if bottom.has_area() and x < bottom.end.x + gap and x + sz.x > bottom.position.x - gap:   # panel_spot's own test
		var above := floorf(bottom.position.y - gap - top - rest)
		if above >= _info_least(full):
			room = minf(room, above)
		elif pad_row != null and pad_row.visible and floorf(bottom.position.y - gap - top - pinned) >= GameTheme.px(MID_CLEAR):
			# SPACE: a launch pad with a ship on it has the longest panel: its middle part scrolls, off the pack bar.
			return _scroll_mid(top + pinned, x, sz, bottom, on)
		elif root.size.y < GameTheme.px(LOW_SCREEN) and floorf(bottom.position.y - gap - top - pinned) >= GameTheme.px(MID_CLEAR):
			# small-screens: on a low window (568x320) a farm's card fits the screen's height, so it lay over the hotbar
			# and the menu bar. The whole middle part scrolls above them, as it does for a card taller than the screen.
			return _scroll_mid(top + pinned, x, sz, bottom, on)
		else:
			tight = root.size.y >= GameTheme.px(LOW_SCREEN)      # a low window's card stays as it was
	# small-9: the reason line above takes room, so the hint gives some before the details scroll: its first sentence stays.
	if (tight or _info.visible and full > room) and _hint.visible and _hint.text == HINT_STORE:
		_hint.text = HINT_REMOVE
		_fit_info(x, sz, tops)
		return true
	# v034-join: too few details left to scroll (the smelter's card lay over the pack box): the whole middle part scrolls,
	# down to MID_MIN (a burning, worn coal generator nobody can reach: four red lines).
	if tight and floorf(bottom.position.y - gap - top - pinned) >= GameTheme.px(MID_MIN):
		return _scroll_mid(top + pinned, x, sz, bottom, on, MID_MIN)
	# panel-1222: even the shortest details leave it past the screen (a crew, automation and level details together):
	# the whole middle part scrolls instead, and the title, the red lines and the action buttons stay.
	if room < (_info_least(full) if _info.visible else 0.0):
		return _scroll_mid(top + pinned, x, sz, bottom, on)
	var mid_on := _mid_box.vertical_scroll_mode != ScrollContainer.SCROLL_MODE_DISABLED
	if mid_on:
		_mid_box.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
		_mid_box.custom_minimum_size.y = 0.0
	return _scroll_info(full, room, on) or mid_on

## The middle part scrolls in the room left between `used` (the top, title, red lines and buttons) and the hotbar, or
## the screen's bottom when that would leave less than `clear`. True = the panel's height changed.
func _scroll_mid(used: float, x: float, sz: Vector2, bottom: Rect2, info_on: bool, clear := MID_CLEAR) -> bool:
	if info_on:
		_info_box.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
		_info_box.custom_minimum_size.y = 0.0
	var h := floorf(root.size.y - GameTheme.px(2) - used)
	var gap := GameTheme.px(2)
	if bottom.has_area() and x < bottom.end.x + gap and x + sz.x > bottom.position.x - gap:
		var above := floorf(bottom.position.y - gap - used)
		if above >= GameTheme.px(clear):
			h = above
	h = maxf(h, GameTheme.px(MID_MIN))
	if pad_row != null and pad_row.visible:
		h = _whole_buttons(h)
	var was := _mid_box.vertical_scroll_mode != ScrollContainer.SCROLL_MODE_DISABLED
	if was and _to_levels:
		_to_levels = false
		_mid_box.set_deferred(&"scroll_vertical", int(levels.position.y))
	if was and is_equal_approx(_mid_box.custom_minimum_size.y, h):
		return info_on
	_mid_box.custom_minimum_size.y = h
	_mid_box.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	return true

## Lane space-test-5: `h`, or as much less that no button of the middle part is cut in two by its lower edge.
func _whole_buttons(h: float) -> float:
	var out := h
	for b: Control in _mid.find_children("*", "BaseButton", true, false):
		if b.is_visible_in_tree():
			var top := b.get_global_rect().position.y - _mid.get_global_rect().position.y
			if top < h and top + b.size.y > h:
				out = minf(out, floorf(top - GameTheme.px(1)))
	return out if out >= GameTheme.px(MID_MIN) else h

## The least height of the details: INFO_MIN less what the reason line above them (_why) takes, one line at least.
func _info_least(full: float) -> float:
	var least := GameTheme.px(INFO_MIN)
	if _why.visible:
		least = maxf(least - _why.get_combined_minimum_size().y - GameTheme.px(2), GameTheme.px(INFO_LINE))
	return minf(full, least)

func _scroll_info(full: float, room: float, on: bool) -> bool:
	if full <= room or not _info.visible:
		if on:
			_info_box.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
			_info_box.custom_minimum_size.y = 0.0
		return on
	var h := maxf(room, _info_least(full))
	if on and is_equal_approx(_info_box.custom_minimum_size.y, h):
		return false
	_info_box.custom_minimum_size.y = h
	_info_box.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	return true

## Top-left of a `sz` panel at the right edge of `view`: below every rect in `tops` it would overlap
## horizontally (resource bar, minimap), above `bottom` (the bottom HUD cluster) if it overlaps that.
## If it can't clear both it stays below the tops (on screen) and the bottom cluster is what it covers.
static func panel_spot(view: Vector2, sz: Vector2, tops: Array, bottom: Rect2) -> Vector2:
	var gap := GameTheme.px(2)
	var x := view.x - GameTheme.px(5) - sz.x
	var y := GameTheme.px(3)
	for t: Rect2 in tops:
		if t.has_area() and x < t.end.x and x + sz.x > t.position.x:   # a real overlap (integ4: a 1 px wider panel used to drop below the bar)
			y = maxf(y, t.end.y + gap)
	var y_max := view.y - GameTheme.px(5) - sz.y
	if bottom.has_area() and x < bottom.end.x + gap and x + sz.x > bottom.position.x - gap:
		y_max = minf(y_max, bottom.position.y - gap - sz.y)
	return Vector2(x, maxf(minf(y, view.y - GameTheme.px(2) - sz.y), 0.0) if y > y_max else y)

## Where main puts the speed/zoom badge (hud.set_status_right / set_status_below) while the panel is open: where
## it is without the panel (right edge, under the minimap when that shows, else at the top); the panel sits under
## it. (-1, -1) = closed.
func status_spot() -> Vector2:
	if not panel.is_visible_in_tree():
		return Vector2(-1, -1)
	return Vector2(root.size.x - GameTheme.px(4), _badge_y())

## words-1222: the badge's right edge for main (-1 = closed): the right column, or left of the panel when a tall one
## reaches the badge's line ("Speed 3x Zoom 1x" was printed over its title and close button).
func badge_right() -> float:
	var x := status_spot().x
	var card: Control = panel if panel.is_visible_in_tree() else _ship_card()
	if card == null:
		return x
	var pr := card.get_global_rect()
	return pr.position.x - 4.0 * _view_k() if pr.intersects(badge_rect()) else x   # (Letters and the players badge: hud.place_chips)

## Top of the badge's line as main passes it to hud.set_status_below (the label sits 2 art px lower).
func _badge_y() -> float:
	if _extra != null and _extra.is_visible_in_tree():
		return maxf(_extra.get_global_rect().end.y, planet_end)
	return _view_k()

## The badge's line in the right column (screen px; wide enough for "PAUSED   Zoom 0.25x"). Sized with the scale
## of this HUD's own viewport (the badge's font follows it), not the shared GameTheme.ui_scale, which the last themed
## root built anywhere sets (in the tests a 1x window): a 1x-tall line let the panel ride up into a 2x badge.
func badge_rect() -> Rect2:
	var k := _view_k()
	var w := 112.0 * k
	return Rect2(root.size.x - 4.0 * k - w, _badge_y(), w, (2 + BADGE_ART) * k)

## space-small-3: the Letters button and the players badge of a shared world hang under the speed line. Their own place in the
## right column, like badge_rect(): not where they are now, or a card and the badges would keep moving out of each other's way.
func chip_rect() -> Rect2:
	var p := get_parent()
	var h = p.get("hud") if p != null else null
	if h == null or not is_instance_valid(h) or not h.has_method("chip_row"):
		return Rect2()
	return h.chip_row(root.size.x - 4.0 * _view_k(), _badge_y())

## All that hangs in the top right corner under the minimap: a card there starts below it.
func badge_rects() -> Array:
	return [badge_rect(), chip_rect()]

## The ui scale of the viewport this HUD is in (GameTheme.scale_for of its size; in the game = GameTheme.ui_scale).
func _view_k() -> float:
	if root == null or not root.is_inside_tree():
		return float(GameTheme.ui_scale)
	return float(GameTheme.scale_for(root.get_viewport_rect().size))

## For the pause menu and the toast (ui/hud.gd finds this node by these methods): the resource bar, the bottom
## cluster (hotbar column, pack box, health bar, recent strip) and the menu bar itself, as screen rects.
func top_rect() -> Rect2:
	return _res_bar.get_global_rect() if _res_bar != null and _res_bar.is_visible_in_tree() else Rect2()

func bottom_rect() -> Rect2:
	return _hotbar_rect()

## The same cluster piece by piece (bottom_rect is one box around all of it): a column in the left corner may stand
## beside the health bar and above the F slot (ui/goal_cards.gd).
func bottom_rects() -> Array:
	if _hotbar_col == null or not _hotbar_col.is_visible_in_tree():
		return []
	var pr := pack_box.get_global_rect()
	var cx := _hotbar_col.get_global_rect().get_center().x
	var out: Array = [_hotbar_col.get_global_rect(), pr, Rect2(Vector2(2.0 * cx - pr.end.x, pr.position.y), pr.size)]
	if menu_bar.recent_box.is_visible_in_tree():
		out.append(menu_bar.recent_box.get_global_rect())
	var p := get_parent()
	var sv = p.get("hud_survival") if p != null else null
	if sv != null and is_instance_valid(sv) and sv.get("breath_bar") is Control and sv.breath_bar.is_visible_in_tree():
		out.append(sv.breath_bar.get_global_rect())      # playfix-1222: it lay under the goal cards at 1280x720: drowning, unseen
	return out

func menu_bar_rect() -> Rect2:
	return menu_bar.bar_rect() if menu_bar != null and menu_bar.is_visible_in_tree() else Rect2()

## lane charter2: the right-docked panels the toast keeps off (the open building panel, main's minimap), screen rects.
func side_rects() -> Array:
	var out: Array = []
	if panel != null and panel.is_visible_in_tree():
		out.append(panel.get_global_rect())
	if _extra != null and _extra.is_visible_in_tree():
		out.append(_extra.get_global_rect())
	var ship_card := _ship_card()
	if ship_card != null:
		out.append(ship_card.get_global_rect())
	return out

## SPACE: the card of a ship in the open has the panel's place (null = not up).
func _ship_card() -> Control:
	var c := root.get_node_or_null("ShipCard") as Control
	return c if c != null and c.is_visible_in_tree() else null

func show_building(sim, id: int) -> void:
	var c = Contract.colony(sim)
	var b = c.building(id) if c != null else null
	if b == null:
		panel.visible = false
		return
	var mark: bool = c.is_unreachable(b)
	if auto.building_id != id or not panel.visible or mark != _way_mark or Time.get_ticks_msec() - _way_at >= WAY_MS:
		_way_at = Time.get_ticks_msec()
		_way_mark = mark
		_way_word = ShutIn.status(c, b)
	if auto.building_id != id or not panel.visible:
		auto.show_building(sim, id)      # a fresh open: forgets clicks still in flight
		charter.show_building(sim, id)
		levels.show_building(sim, id)
		_info_box.scroll_vertical = 0
		_mid_box.scroll_vertical = 0
		_to_levels = false
	else:
		auto.refresh(sim)                # refresh() calls this 4x a second while the panel is open
		charter.refresh(sim)
		levels.refresh(sim)
	ports_row.show_building(sim, id)
	pad_row.show_building(sim, id)
	if not b.done:
		auto.visible = false
	panel.visible = true
	var d: Dictionary = Defs.bdef(b.kind)
	var lname := LevelsPanel.level_title(b)     # v0.2.4 LV-D: "Brick townhouse" at L3; the "L3" is levels.badge
	_set_title((lname if lname != "" else d.name) + ("" if b.done else " (construction site)"))
	# v0.2.1 L20: a family's arms workshop is private: no recipe, staffing or automation the government can't set,
	# just who it sells to and its open deals with the armoury.
	var arms_shop: bool = b.done and ArmsMarketPanel.is_private_shop(b)
	var why := ""
	if arms_shop:
		_info.text = "\n".join(ArmsMarketPanel.shop_lines(c, b))
		auto.visible = false
	else:
		var parts := building_parts(sim, b)
		why = "\n".join(parts[0])
		_info.text = "\n".join(parts[1])
	# Lane pub-priv: leads with who owns it. A private thing (a family arms shop too) says "Private - run by Family N"
	# in both modes; the public line shows in citizens worlds only (v0.2.1 arms2: the one place, no second copy).
	# Lane v021-J4: wage jobs on = the Public / Private badge under the title says it instead (no second copy), and
	# a school / clinic / market house adds its own lines.
	var jobs := UiApi.jobs_on(sim)
	if jobs:
		var more := jobs_lines(sim, b)
		if more != "":
			_info.text += ("\n" if _info.text != "" else "") + more
	else:
		_info.text = OwnView.with_own_line(sim, b, _info.text)
	var staff := company_staff_line(sim, b)
	if staff != "":
		_info.text += ("\n" if _info.text != "" else "") + staff
	var al := alert_line(sim, b, _way_word)
	if al == SHUT_LINE:
		why = shut_why(why)
		al = ""
	_show_why(why)
	_show_badge(sim, b, jobs)
	_show_rent(sim, b, jobs)
	if _alert.text != al:
		_alert.text = al
		_alert.visible = al != ""
	var fix := al.contains(NO_CREW_ROUTE)
	if _alert_fix.visible != fix:
		_alert_fix.visible = fix
	# The automation target row drops its output's name (kept in its tooltip) when a line above already names
	# it: that name made the panel too wide to sit right of the resource bar. refresh() shows it again each time.
	if auto.out_name.visible and auto.out_name.text != "":
		auto.out_name.visible = not (_why.text + "\n" + _info.text).to_lower().contains(auto.out_name.text.to_lower())
	var cap := Levels.crew_max(b)        # lane panel-1222: the level's crew, as the sim counts it
	var cit_on := UiApi.on(sim)          # lane bldg-crew: citizens on = who works here, Add crew and Move instead
	var held: bool = b.has("held")       # war-l5: civ soldiers have it: no workers, no removing
	# lane owner-panel: the sim refuses every staffing order for an economy building, so no staffing controls there
	var staffed: bool = b.done and cap > 0 and not arms_shop and not held and not OwnView.is_econ(OwnView.owner_kind(b))
	_workers_row.visible = staffed and not cit_on
	_workers_label.text = " %d / %d " % [b.workers, cap]
	_show_crew(sim, b, staffed and cit_on)
	var kept := keeps_toast(sim, b) != ""   # lane v021-uipolish: a family's own building can't be removed (jobs on), nor a company's
	_cancel.visible = not b.done and not kept
	_hint.visible = (bool(d.get("buildable", true)) or Defs.is_bridge(String(b.kind))) and not kept \
		and not charter.busy() and _hand == "" and not held   # lane ui-words: not under "Sign it"; with a building in hand a click places
	_upgrade_sim = sim
	_show_upgrade(c, b)
	_hint.text = HINT_STORE if b.done else "Or hold left click on it to cancel."
	if b.done and int(b.get("eo", 0)) > 0:
		# lane fix-1222: a closed company's. Its own line on this panel already names the company and says "with no refund".
		_hint.text = "Hold left click to remove it. Only the goods inside come back." if OwnView.owner_kind(b) == OwnView.COMPANY_CLOSED \
			else "Hold left click to remove it. A company built it, so only the goods inside come back."
	if b.done and Charter.locked_in(c, b):
		_hint.text = "The town charter was signed here: the Town Hall stays."   # lane charter2: the sim refuses removal too
	_place_panel()

## Nobody can get in: that first, then the other reasons it stands still. Not the quarry's "build another one closer":
## taking one building away is the step here.
static func shut_why(why: String) -> String:
	var out := [SHUT_LINE]
	for l in why.split("\n", false):
		if l != ROCK_FAR:
			out.append(l)
	return "\n".join(out)

## small-9: why the building stands still, above everything that scrolls ("" hides the line). Red when something is wrong.
func _show_why(text: String) -> void:
	if _why.text == text:
		return
	_why.text = text
	_why.visible = text != ""
	if Array(text.split("\n")).all(func(l): return CALM.any(func(c): return String(l).begins_with(c))):
		_why.remove_theme_color_override("font_color")
	else:
		_why.add_theme_color_override("font_color", ALERT_RED)

## v0.2.2: a finished bridge with a kind above it shows "Upgrade to <kind> (<price>)", greyed with the reason
## (Bridges.upgrade_error) when the sim would refuse; hidden on sites and at the top kind.
func _show_upgrade(c, b: Dictionary) -> void:
	var txt := upgrade_text(c, b)
	_upgrade.visible = txt != ""
	if txt == "":
		return
	_upgrade_id = int(b.id)
	var why := Bridges.upgrade_error(c, int(b.id), Bridges.next_kind(String(b.kind)))
	_upgrade.text = txt if why == "" else "%s - %s" % [txt, why]
	_upgrade.disabled = why != ""

## "Upgrade to Stone bridge (24 stone, 12 cut stone)" for a finished bridge with a kind above it, else "".
static func upgrade_text(c, b: Dictionary) -> String:
	if not Defs.is_bridge(String(b.kind)) or not b.done:
		return ""
	var to := Bridges.next_kind(String(b.kind))
	if to == "":
		return ""
	var per: Array = Defs.BUILDINGS_BRIDGE[to].cost
	var tot: Array = []
	for r in per.size():
		tot.append(int(per[r]) * Bridges.span_len(b))
	return "Upgrade to %s (%s)" % [String(Defs.BUILDINGS_BRIDGE[to].name), Contract.cost_text(tot)]

## Lane v021-J4 (Owen: "an obvious thing so you can tell public stuff from private stuff the government can't
## use"): wage jobs on = a badge under the panel title, the ownership chip and a word in its owner's colour, as the
## map keys (Inventory.own_key). Private: "Private: owned by Family N" and that the government can't use it (its
## rule controls are gone too: no automation, no Add crew or Move). Public: who it is for. Never made with jobs off.
func _show_badge(sim, b: Dictionary, on: bool) -> void:
	if not on:
		if _badge != null and _badge.visible:
			_badge.visible = false
		return
	var k := OwnView.code(sim, b)
	var t := OwnView.own_line(sim, b) if OwnView.is_econ(k) else badge_text(k, String(b.kind))
	var pub := OwnView.is_public(k)
	var key := "%s|%s" % [pub, t]
	if key != _badge_key:
		_badge_key = key
		if _badge != null:
			_badge.queue_free()
		_badge = Inventory.own_key(pub, t)
		_badge.name = "OwnBadge"
		var w: Label = _badge.get_node("Word")
		if not pub and k < 0:                          # a company has no crest: no chip, plain words
			_badge.get_child(0).visible = false
			w.add_theme_color_override("font_color", preload("res://game/art/own_marks.gd").COMPANY_TEXT)
		w.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		w.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		GameTheme.set_min(w, Vector2(PANEL_WRAP - 16, 0))
		var v := _alert.get_parent()
		v.add_child(_badge)
		v.move_child(_badge, _alert.get_index())
	if not _badge.visible:
		_badge.visible = true

## Lane v021-uipolish: with wage jobs on the government can't use a family's private building, so the player can't
## remove (or cancel) one either: the panel hides the remove hint and Cancel, and the hold-to-remove / cancel inputs
## (game/main.gd, game/build_mode.gd) refuse it. Only a living family's (OwnershipView.code > 0); a gone family's
## building, public ones and every building with jobs off stay removable as before.
static func family_keeps(sim, b) -> bool:
	if b == null or not UiApi.jobs_on(sim):
		return false
	return OwnView.code(sim, b) > 0

const FAMILY_KEEPS_TOAST := "A family owns that: the government can't remove it"
const COMPANY_KEEPS_TOAST := "A company owns that: the government can't remove it"

## Lane fix-1222: why the player can't remove or cancel b: a living family's, or a working company's (the sim's own rule,
## Colony.company_keeps). "" = they can.
static func keeps_toast(sim, b) -> String:
	if family_keeps(sim, b):
		return FAMILY_KEEPS_TOAST
	return COMPANY_KEEPS_TOAST if ColonySim.company_keeps(b) else ""

## Lane owner-panel: a working company's own staff and pay in b, in the Businesses page's words and numbers. "" = not a
## company's building, or its staff work somewhere else.
static func company_staff_line(sim, b: Dictionary) -> String:
	if not b.done or OwnView.owner_kind(b) != OwnView.COMPANY:
		return ""
	var f := OwnView.company(sim, b)
	if f.is_empty() or not bool(f.here) or (int(f.workers) == 0 and int(f.posts) == 0):
		return ""                                      # "Staff 0 of 0 posts" says nothing
	return "%s. Pay: %s a day each." % [BusinessPage.staff_words(int(f.workers), int(f.posts)), f.wage]

## The badge's words for ownership code k (OwnershipView.code): public, a gone family or a family. The economy's
## buildings use OwnershipView.own_line.
static func badge_text(k: int, kind: String) -> String:
	if k == 0:
		return "Private: its family is gone\nGovernment can't use it"
	if k > 0:
		return "Private: owned by Family %d\nGovernment can't use it" % k
	if Defs.is_jobs_kind(kind):
		return "Public: open to every family"
	return "Public: government-run"

## Lane v021-J4: a school / university / clinic's staff and pupils, a market house's owner, tenant, price and rent
## (UiApi.school_text / house_text; "" for other buildings). Lane v022-storage: a store's owner, space and rent.
static func jobs_lines(sim, b: Dictionary) -> String:
	if not b.done:
		return ""
	var bid := int(b.id)
	var out: Array = []
	for t in [UiApi.school_text(sim, bid, String(b.kind)), UiApi.house_text(sim, bid), UiApi.store_text(sim, bid)]:
		if t != "":
			out.append(t)
	return "\n".join(out)

## Lane v022-storage (default 5): Owen marks a finished public store "For rent" (or stops) with this button: the
## cit_store command, host-authoritative like the + / - (the rent goes to the public stockpile). Only with wage jobs
## on and before the charter (after it every good is the town's). The words follow the sim's listing.
func _show_rent(sim, b: Dictionary, jobs: bool) -> void:
	var vis: bool = jobs and bool(b.done) and int(b.get("own", 0)) == 0 and PrivStore._is_store_kind(String(b.kind)) \
		and not bool(UiApi.cit(sim).chartered)
	if rent_store.visible != vis:
		rent_store.visible = vis
	if not vis:
		return
	_rent_id = int(b.id)
	_rent_tick = int(sim.tick)
	var st = UiApi.cit(sim).hh.stores
	_rent_on = st != null and st.listed(_rent_id)
	var t := "Stop renting out spare space" if _rent_on else "Rent out spare space"
	if rent_store.text != t:
		rent_store.text = t
		rent_store.tooltip_text = "Families whose goods don't fit at home rent the free room here by the day; " \
			+ "the rent goes to the public stockpile" if not _rent_on else "Stop taking new renters (renters keep their space)"

## Lane bldg-crew: the crew section in place of the - / + row (citizens on only; never made with citizens off).
func _show_crew(sim, b: Dictionary, on: bool) -> void:
	if not on:
		if crew != null and crew.visible:
			crew.visible = false
		return
	if crew == null:
		crew = BldgCrew.new()
		var v := _workers_row.get_parent()
		v.add_child(crew)
		v.move_child(crew, _workers_row.get_index() + 1)
		crew.command.connect(func(cmd: Dictionary): command.emit(cmd))
		crew.move.connect(func(aid: int): crew_move.emit(aid))
		crew.toast.connect(func(t: String): crew_toast.emit(t))
	if not crew.visible:
		crew.visible = true
	crew.show_building(sim, b)

static func _rname(r: int) -> String:
	return String(Defs.RES_NAMES[r])

## "n name" with the singular for one ("1 part", "1 log", "2 parts"); mass nouns (stone, iron) stay as they are.
static func _nres(n: int, r: int) -> String:
	return Defs.counted(n, r)

## The building panel's info lines, driven by the building's data: each BUILDINGS key that a
## kind has adds its section (store, beds, gather, recipe, pen), so a new kind needs no UI code.
## Farm and campfire have no data key (the sim special-cases them by kind too).
const ALERT_RED := Color(1.0, 0.36, 0.3)

## The building panel's red line: colonists can't reach it (colony.building_status == "unreachable",
## lane simfix4; before, only a toast said so). "" = nothing wrong there. `st` = ShutIn.status, if the caller has it.
static func alert_line(sim, b: Dictionary, st := "?") -> String:
	var c = Contract.colony(sim)
	if st == "?":
		st = ShutIn.status(c, b)
	if st == "shut in":
		return SHUT_LINE
	if st != "unreachable":
		return ""
	var head := "Builders can't reach this site"
	var gather: bool = b.done and Defs.bdef(b.kind).has("gather")
	if b.done:
		head = "Workers can't reach anything to gather" if gather else "Workers can't reach this building"
	var why := no_walk_route_line(c, b)
	if why != "":
		return head + "\n" + why
	return head if gather else head + "\n" + UNREACH_STEP

## Lane fs-final (simp-c finding): the home-side red line's next step. True to the sim: Pathfind walks only passable
## terrain past other buildings (World.passable), so moving what blocks the way or bridging water (bridges.gd clears
## the flag) gives a way there; a road only speeds walking (Defs.ROAD_SPEED_PCT) and makes no new way.
const UNREACH_STEP := "Clear a path or build a bridge to it."

## Lane closed-off: the red line's status word, asked when the panel opens, when the town's own mark
## comes or goes, and else once a second, not at every refresh.
const WAY_MS := 900              # refresh() comes every 250 ms: the fourth one asks
var _way_at := 0
var _way_mark := false
var _way_word := ""
const SHUT_LINE := "Nobody can get in: buildings stand all round it.\nTake one of them away to open a way."

## v0.2.3 polish2 (item 5) + crew boats (lane v023-crewsail): why and what to do, when no walk joins the crate to a
## claim building (the sim's own test: Colony._cut_off, the one outpost placement and the home rule use). Outposts
## rule 2 accepts a coastal claim with no land route; its crews sail there from a home dock or harbour
## (sim/crew_sail.gd), so the why is the missing boat route. "" = a walk or a crossing exists (the red line then has
## some other cause; the head line says it). Claim buildings only: a home-side site with no walk is refused at
## placement. (Suite run 49490403285: a line on a home-side building made the 1280 panel 80 px taller, over the minimap.)
static func no_walk_route_line(c, b: Dictionary) -> String:
	var op := _isle_op(c, b)
	if op == 0 or not CrewSail.known(c, op).is_empty():
		return ""
	return _no_crossing_text(c, op)

## The island outpost a claim building (or the outpost itself) belongs to, when no walk joins it to home; else 0.
static func _isle_op(c, b: Dictionary) -> int:
	if c == null or not c.has_method("_cut_off") or not ("w" in b and "h" in b):
		return 0
	var op := int(b.id) if String(b.kind) == "outpost" else (int(c.claim_op(b)) if c.has_method("claim_op") else 0)
	if op == 0 or not c._cut_off(posmod(int(b.x), Defs.WORLD_W), int(b.y), Vector2i(int(b.w), int(b.h))):
		return 0
	return op

## Lane simp-a (review item 2): both "can't get here" lines end with the next step, and the panel shows a
## "Place dock" button under them (keyed on NO_CREW_ROUTE).
const NO_CREW_ROUTE := "Crews can't get here"

static func _no_crossing_text(c, op: int) -> String:
	if CrewSail.home_ports(c).is_empty():
		return NO_CREW_ROUTE + ": place a dock at home, on water that reaches this coast."
	var ob = c.building(op)
	var xg = ob.get("xg") if ob != null else null
	if xg is Dictionary and xg.has("f"):
		return NO_CREW_ROUTE + ": your home dock has no water route here. Place a dock on water that reaches this coast."
	return "Crews will sail here from your home dock."

## v0.2.3 crew boats: the info line on an island claim's panel ("" elsewhere, and while the red line already says
## why). Read only: the crossing the sim found (CrewSail.known), never a search from the UI.
static func crew_sail_line(c, b: Dictionary) -> String:
	var op := _isle_op(c, b)
	if op == 0:
		return ""
	var x := CrewSail.known(c, op)
	if x.is_empty():
		if c.has_method("building_status") and c.building_status(b) == "unreachable":
			return ""            # alert_line says it in red
		return _no_crossing_text(c, op)
	var nm := "dock"
	var tr = CrewSail._tr(c)
	if tr != null:
		var pr: Dictionary = tr.port(int(x.port))
		if not pr.is_empty():
			nm = String(DTr.PORT_NAMES.get(int(pr.kind), "Dock")).to_lower()
	return "Crews sail from the home %s, about %d s" % [nm, maxi(1, (CrewSail.ticks_of(x) + 29) / 30)]

## v0.2.2: a finished bridge's lines: its span, what crosses it, its health.
static func bridge_lines(sim, b: Dictionary) -> Array:
	var c = Contract.colony(sim)
	var lv := Bridges.level_of(String(b.kind))
	var who := "People, your hero, foot soldiers and hand carts cross."
	if lv == 2:
		who = "People, carts, wagons and guns cross; motor vehicles can't."
	elif lv >= 3:
		who = "Everything crosses, trucks and armour too."
	var hp := Bridges.hp_of(b)
	var dmg := 0
	if sim != null and "relations" in sim and sim.relations != null and c != null:
		dmg = int(sim.relations.bld_damage(int(c.pid), int(b.id)))
	return ["Spans %d tiles of water. Walkers move at road speed on it." % Bridges.span_len(b), who,
		"Health: %d / %d%s" % [maxi(0, hp - dmg), hp, "  (rebuild it if it falls)" if dmg > 0 else ""]]

## v0.2.3 outposts (lane out-ui; design rule 5-6): "At outpost: N" (the store total, then its goods) and the
## porter slots. Read from the sim (Outposts.store_of, the row's workers / the kind's cap): never a second count.
static func outpost_lines(c, b: Dictionary) -> Array:
	var st: Dictionary = Outposts.store_of(c, int(b.id))
	var keys: Array = st.keys()
	keys.sort()
	var total := 0
	var parts: Array = []
	for g in keys:
		var n := int(st[g])
		if n > 0:
			total += n
			parts.append("%d %s" % [n, _rname(int(g))])
	var lines: Array = ["At outpost: %d" % total + (" (%s)" % ", ".join(parts) if not parts.is_empty() else "")]
	lines.append("Room: %d more" % Outposts.store_room(c, int(b.id)))
	lines.append("Porters: %d / %d carry it home" % [int(b.get("workers", 0)), Levels.crew_max(b)])
	return lines

## war-l5: an outpost civ soldiers took: whose it is and how to get it back.
static func held_lines(sim, c, b: Dictionary) -> Array:
	var lines: Array = ["Held by %s. Its store is lost." % sim.civs.civ_name(int(b.held) - 1),
		"Keep your soldiers here for 60 seconds to win it back."]
	var s: int = sim.civ_war.siege.back_seconds(int(c.pid), int(b.id))
	if s > 0:
		lines.append("Winning it back: %d of 60 seconds" % s)
	return lines

## words-1222: a family's own site waits because the family has none of a good it still needs (families do not get
## goods out of the town's store): "This family is saving up for planks (0 of 30)." "" = that is not why.
static func family_saving_line(sim, b: Dictionary) -> String:
	var cit = UiApi.cit(sim)
	var own := int(b.get("own", 0))
	if cit == null or own <= 0 or cit.chartered or b.done:
		return ""
	var cost: Array = Defs.cost_of(b)
	var parts := PackedStringArray()
	for r in mini(cost.size(), Defs.RES_COUNT):
		if int(cost[r]) > int(b.delivered[r]) + int(b.incoming[r]) and int(cit.held(own, r)) <= 0:
			parts.append("%s (%d of %d)" % [_rname(r), int(b.delivered[r]), int(cost[r])])
	return "This family is saving up for %s." % " and ".join(parts) if not parts.is_empty() else ""

## v030-clicks 13: who builds a site. With citizens a public one is the works crew's (and the hero's), a family's own
## one is the family's alone (sim/citizens/host_colony.gd may_site); without citizens anyone idle builds it.
static func builder_line(sim, b: Dictionary) -> String:
	if UiApi.cit(sim) == null:
		return "Idle colonists haul and build."
	if int(b.get("own", 0)) == 0:
		return "The works crew or your hero builds this."
	return "Its family brings the goods and builds this."

## The government pays for this one: it is told what the building waits for and what to do.
static func public_wait(b: Dictionary) -> bool:
	return int(b.get("own", 0)) == 0 and not b.has("eo")

static func building_lines(sim, b: Dictionary) -> Array:
	var p := building_parts(sim, b)
	return p[0] + p[1]

## small-9: [why it stands still, everything else]. The panel keeps the first part above its scrolling details.
static func building_parts(sim, b: Dictionary) -> Array:
	var c = Contract.colony(sim)
	var d: Dictionary = Defs.bdef(b.kind)
	var lines: Array = []
	if not b.done:
		var parts: Array = []
		for r in Defs.RES_COUNT:
			if Defs.cost_of(b)[r] > 0:
				parts.append("%d/%d %s" % [b.delivered[r], Defs.cost_of(b)[r], _rname(r)])
		lines.append("Materials: " + (", ".join(parts) if not parts.is_empty() else "none needed"))
		if public_wait(b):
			lines.append_array(Contract.wait_lines(c, Defs.cost_of(b), b.delivered))
		lines.append("Built: %d%%" % int(100.0 * b.progress / maxi(1, Defs.build_of(b) * 100)))
		var saving := family_saving_line(sim, b)
		lines.append(saving if saving != "" else builder_line(sim, b))
		if b.has("was"):
			lines.append("Upgrading the %s: it stays open until this is done." % String(Defs.bdef(String(b.was)).name).to_lower())
		var cs0 := crew_sail_line(c, b)   # v0.2.3 crew boats: an island site's builders sail
		if cs0 != "":
			lines.append(cs0)
		return [[], lines]
	var why: Array = []
	d = Levels.row(b)   # panel-1222: what it has at the level it stands at (beds, store, pace), not its first one
	if b.has("up") and int(b.get("up_by", 0)) == 0 and public_wait(b):   # v0.3.1: also while the levels section is folded
		lines.append_array(Contract.wait_lines(c, Levels.step_cost(String(b.kind), int(b.up)), b.get("up_dl", []), "Level %d waits" % int(b.up)))
	if String(b.kind) == Outposts.KIND:   # v0.2.3 outposts: what waits here for the porters / ports to carry home
		lines.append_array(held_lines(sim, c, b) if b.has("held") else outpost_lines(c, b))
	var cs := crew_sail_line(c, b)        # v0.2.3 crew boats: an island claim's workers / porters sail
	if cs != "":
		lines.append(cs)
	if Defs.is_bridge(String(b.kind)):
		lines.append_array(bridge_lines(sim, b))
		return [[], lines]
	if d.has("store"):
		lines.append("Holds %d goods. Colony storage: %s/%s%s" % [int(d.store), EconUi.short(c.stock_total()), EconUi.short(c.capacity()),
			"  FULL" if c.storage_free() <= 0 else ""])
	if d.has("beds"):
		var beds := int(d.beds)
		var used := 0
		for a in c.agents:
			used += int(a.sh == b.id)
		lines.append("Beds used: %d/%d%s" % [used, beds, "  (sheltering now)" if sim.shelter_call() else "  (nights and storms)"])
		lines.append("Colony: %d colonists, %d beds" % [c.population(), c.housing_capacity()])
	if d.has("gather"):
		var got: Array = []
		for tt in d.gather:
			if Defs.GATHER.has(tt):
				var nm := _rname(int(Defs.GATHER[tt][0]))
				if not got.has(nm):
					got.append(nm)
		lines.append("Gathers %s within %d tiles." % [" and ".join(got), int(d.get("radius", 0))])
	if b.kind == "farm":
		var grow := 0
		var ripe := 0
		for tk in b.field:
			var p := Defs.key_tile(tk)
			var tt: int = sim.world.tile(p.x, p.y)
			grow += int(tt == Defs.Terrain.CROP)
			ripe += int(tt == Defs.Terrain.RIPE)
		var indoor := Levels.lv(b) >= Levels.FARM_INDOOR   # lane farm-levels: a greenhouse and up has no fields
		lines.append("Grows indoors: no fields, no drought" if indoor else "Fields %d: %d growing, %d ripe" % [b.field.size(), grow, ripe])
		var dry := "" if indoor else WeatherChip.drought_line(c)   # lane sun-l6: "" with the weather off
		if dry != "":
			lines.append(dry)
		if c.grows_wheat():
			lines.append("Harvests: wheat (mill staffed, colony wheat %d/%d)" % [int(c.stock[Defs.Res.WHEAT]), Defs.WHEAT_TARGET])
		else:
			lines.append("Harvests: food (wheat needs a staffed mill)")
	if b.kind == "campfire":
		lines.append("Keeps colonists within %d tiles warm at night." % Defs.WARM_RADIUS)
		lines.append("Night creatures won't enter its light (%d tiles)." % Defs.LIGHT_RADIUS)
	if d.has("recipe"):
		var rc: Dictionary = d.recipe
		var i_r := int(rc["in"])
		var o_r := int(rc["out"])
		lines.append("%s waiting: %d/%d (+%d coming)" % [_rname(i_r).capitalize(), int(b.inp[i_r]),
			Automation.in_cap(b), int(b.inp_inc[i_r])])
		var bt := Levels.batch_of(d)
		var in_n := int(rc.in_n) * bt
		lines.append("%s -> %s (%.0f s per worker)" % [_nres(in_n, i_r), _nres(int(rc.out_n) * bt, o_r),
			float(rc.ticks) * 100.0 / Levels.speed_of(d) / Defs.TICK_RATE])
		if int(b.inp[i_r]) + int(b.inp_inc[i_r]) < in_n and int(c.stock[i_r]) < in_n:
			why.append("Needs %s in storage." % _rname(i_r))
	if d.has("pen"):
		var herd := int(b.get("herd", 0))
		var pen := int(d.pen)
		var inc := int(b.get("herd_inc", 0))
		lines.append("Sheep: %d/%d in the pen%s" % [herd, pen, "  (+%d being led in)" % inc if inc > 0 else ""])
		lines.append("Fleeces ready: %d/%d" % [int(b.get("fleece", 0)), Defs.FLEECE_CAP])
		if herd >= 2 and herd + inc < pen:
			lines.append("Next lamb in ~%d s" % ceili(float(Defs.BREED_SECONDS - int(b.get("breed", 0))) / (herd / 2)))
		if herd > 0 and int(b.get("fleece", 0)) < Defs.FLEECE_CAP:
			lines.append("Next fleece in ~%d s" % ceili(float(Defs.WOOL_GROW_SECONDS - int(b.get("wool_t", 0))) / herd))
	var s3 := s3_parts(sim, b, d)
	why = s3[0] + why
	lines.append_array(s3[1])
	var held: Array = []
	for r in Defs.RES_COUNT:
		if b.out[r] > 0:
			held.append(_nres(int(b.out[r]), r))
	if not held.is_empty():
		lines.append("Waiting for haulers: " + ", ".join(held))
	return [why, lines]

## Stage 3 state of a finished building in a few compact lines: fire, the craft (mine deposit, research
## project, generator fuel, recipe + waiting inputs), power (output + wind, or the consumer's share),
## the network, wear and the stage 3 status. Nothing for a plain stage 1-2 building that isn't burning.
static func s3_lines(sim, b: Dictionary, d: Dictionary) -> Array:
	var p := s3_parts(sim, b, d)
	return p[0] + p[1]

## small-9: [why it stands still, everything else]. The reasons: fire, the status, then power and the network.
static func s3_parts(sim, b: Dictionary, d: Dictionary) -> Array:
	var c = Contract.colony(sim)
	var why: Array = []
	var link: Array = []     # power reasons: after the status
	var lines: Array = []
	var fire := int(b.get("fire", 0))
	if fire > 0:
		why.append("ON FIRE for %d s: colonists come to put it out" % fire)
	if d.has("craft"):
		var cr: Dictionary = d.craft
		var ins: Array = []
		var waiting: Array = []
		var bt := Levels.batch_of(d)   # a level's cycle: bt x every input and output, at its speed (sim/industry.gd)
		for p in cr.ins:
			var r := int(p[0])
			ins.append(_nres(int(p[1]) * bt, r))
			var inc := int(b.inp_inc[r])
			waiting.append(_nres(int(b.inp[r]), r) + (" (+%d)" % inc if inc > 0 else ""))
		var secs := float(cr.ticks) * 100.0 / Levels.speed_of(d) / Defs.TICK_RATE
		match str(cr.out):
			"deposit":
				var ore := int(b.get("ore", -1))
				var dep := int(b.get("dep", -1))
				if ore >= 0 and dep >= 0:
					lines.append("Digs %s: %d left in the deposit" % [_rname(ore), c.deposit_left(dep)])
				else:
					link.append("No ore or coal under it: " + DEPOSIT_NEXT["no deposit"])
				lines.append("%d per %.0f s per worker" % [int(cr.out_n) * bt, secs])
			"research":
				var cur: String = c.tech.current
				lines.append("Research: %s  %d / %d pts" % [c.tech.name_of(cur), c.tech.progress(cur), c.tech.cost(cur)] if cur != "" 					else "Research: none set (R opens the tech tree)")
				lines.append("%s -> %d pts (%.0f s per worker)" % [" + ".join(ins), int(cr.out_n) * bt, secs])
			"fuel":
				lines.append("Fuel %d s  (1 coal = %d s, refilled below %d s)" % [int(b.get("fuel", 0)), int(cr.out_n), Defs.GEN_FUEL_MAX])
			"crop":   # lane farm-levels: an indoor farm
				var wheat: bool = c.grows_wheat()
				if not b.has("eo") and Growth.company_of(Growth._econ(c), b) < 0:   # cross-fix c4: a company's farm sells by the day
					lines.append("Each worker: %s every %.0f s" % [_nres((Defs.WHEAT_YIELD if wheat else Defs.CROP_YIELD) * bt, Defs.Res.WHEAT if wheat else Defs.Res.FOOD), secs])
			_:
				lines.append("%s -> %s (%.0f s per worker)" % [" + ".join(ins), _nres(int(cr.out_n) * bt, int(cr.out)), secs])
		if not waiting.is_empty():
			lines.append("Waiting: " + ", ".join(waiting))
	if Power.is_node(b):
		var pw = c.power
		var net: int = pw.net_of(b.id)
		if Power.is_generator(b):
			lines.append("Output %d power%s" % [pw.output_of(b), "" if d.has("craft") else "   Wind %d %%" % pw.wind_pct(c)])
		var use := int(d.get("power_use", 0))
		if use > 0:
			var r: int = pw.ratio_of(b)
			if net == 0:
				link.append("No power line in reach (uses %d)" % use)
			elif r <= 0:
				link.append("No power  (uses %d)" % use)
			else:
				(lines if r >= 100 else link).append("Power %d %%  (uses %d)" % [r, use])
		if net != 0:
			var n: Dictionary = pw.network(net)
			lines.append("Network: %d supply / %d demand" % [int(n.get("supply", 0)), int(n.get("demand", 0))])
		elif not Power.is_consumer(b):
			link.append("Not connected: needs a power pole in reach")
	if d.get("wears", false):
		var w := int(b.get("wear", 0))
		lines.append("Wear %d %%%s" % [w, "  (a hauler brings 1 part)" if w >= Defs.WEAR_REPAIR_AT else ""])
	var st: String = c.building_status(b)
	var dry := "Status: " + status_words(c, b, st) if st == "deposit used up" else no_ore_line(c, b, d, st)
	if dry == "":
		dry = no_rock_line(c, b, st)
	if dry != "":
		why.append(dry)
		if st == "worn":
			why.append("Status: worn")
	elif S3_STATUS.has(st) or st.begins_with("waiting for ") or st.begins_with("the town "):
		# ("no deposit" already has its own line above with the step)
		if st == "target reached" or st.begins_with("the town "):
			why.append_array(target_lines(c, b))    # fs-int (d): say it stopped on purpose and when crew come back
		elif st != "no power" and st != "low power":     # the power line above says it already
			why.append("Status: " + status_words(c, b, st))
	return [why + link, lines]

## coal-way, ore-way: a building that stands still because the town has no coal, iron ore or stone for it ("" = it doesn't),
## and the next step in the words of the town's own warning, with what must be researched first (Colony.way_card). A
## family's own shop buys its goods: the town's store says nothing about it.
static func no_ore_line(c, b: Dictionary, d: Dictionary, st: String) -> String:
	if int(b.get("own", 0)) != 0 or not d.has("craft"):
		return ""
	var ins: Array = d.craft.ins
	var bt := Levels.batch_of(d)
	if Industry.uses_crafts(d):                      # it makes several things: what it waits for is its own answer
		ins = [[Industry.waiting_for(b), 1]] if st.begins_with("waiting for ") else []
		bt = 1
	elif st != "no fuel" and (str(d.craft.out) == "fuel" or not st in ["", "worn", "low power"]):
		return ""                                    # it runs, or something else stops it
	for p in ins:
		var r := int(p[0])
		if c.WAYS.has(r) and c._town_held(r) <= 0 and int(b.inp[r]) + int(b.inp_inc[r]) < int(p[1]) * bt \
				and not c.agents.any(func(a): return a.task.get("k", "") == "craft" and int(a.task.get("b", 0)) == int(b.id)):
			return ("No %s in the store. %s" % [_rname(r), c.way_card(r)]).strip_edges()
	return ""

## coal-way: a status and the next step where there is one: for a used-up mine the town's own (Colony.way_card).
static func status_words(c, b: Dictionary, st: String) -> String:
	var good := int(b.get("ore", -1))
	if st != "deposit used up":
		return st
	var way: String = c.way_card(good) if c.WAYS.has(good) else ""
	return st + (" - remove it (refund)" if way == "" else ". " + way)

const ROCK_FAR := "Status: the crew cannot get to its rock. Build a quarry closer to the rock."

## small-9: one of the town's quarries without rock ("" = it has some), also while the town has stone enough: "paused"
## promised that its crew come back. Rock never grows back, so the next step is a new quarry.
static func no_rock_line(c, b: Dictionary, st: String) -> String:
	if b.kind != "quarry" or int(b.get("own", 0)) != 0 or not b.get("done", false):
		return ""
	var stands := st in ["target reached", "nothing in range"] or st.begins_with("the town ")
	var dry := int(b.get("dry", 0))
	if not stands and not (dry != 0 and st == "" and int(b.workers) == 0):
		return ""
	if dry == 2 or dry == c.DRY_FAR:
		return ROCK_FAR
	if dry == 0 and c.gather_tiles("quarry", b.x, b.y) > 0:
		return ""
	var way: String = c.way_card(Defs.Res.STONE)
	return "Status: worked out" + (" - remove it (refund)" if way == "" else ". " + way)

## Lane fs-int (d): the panel's words for the sim's "target reached" (sim/automation.gd target_reached): the building
## stopped on purpose at its Stop at line (or, Stop at 0 in a citizens world, the public store's own line), and its
## crew come back by themselves once the stock drops below it. Read-only.
static func target_lines(c, b: Dictionary) -> Array:
	var t := int(b.get("target", 0))
	if t > 0:
		# ONE short line, as "target reached" was: under the minimap the column is ~33 characters wide and every
		# extra line pushed the panel up over the speed/zoom badge at 1280x720 and 1920x1080 (test_uifix_hud
		# panel_keeps_minimap). The Stop at row right under it shows the number and the resource icon.
		return ["Status: paused till below %d" % t]
	var kept := Contract.saved_input(c, b)       # v0.3.1: it rests for want of stone it may use, not for want of need
	if kept != "" and Contract.left_for(c, b) != "":
		return ["Status: leaves the %s" % kept]      # the whole sentence stands with its crew (bldg_crew.gd)
	if kept != "":
		return ["Status: " + String(c.cit_host.rest_status(b))]
	return ["Status: paused, town has enough"]

## Called every frame while building: only real changes touch the controls (re-adding the colour
## override every frame re-themed and re-shaped the label, and reset_size relaid the box: ~1 ms a frame).
## nits-1224: `keep` = screen rects the tip steps off (the thing just placed, the map's labels), while a spot is free.
func set_tip(text: String, at: Vector2, ok: bool, keep: Array = []) -> void:
	_tip_box.visible = text != ""
	if text == "":
		return
	GameTheme.set_note(tip, text)             # long lines broken, words unchanged: note_text(tip)
	GameTheme.fit_note(_tip_box)
	var col := Color(0.2, 0.42, 0.12) if ok else WARN
	if not tip.has_theme_color_override("font_color") or tip.get_theme_color("font_color") != col:
		tip.add_theme_color_override("font_color", col)
	var view := root.get_viewport_rect().size
	var bar := _hotbar_rect()
	var p := tip_position(at, _tip_box.size, view, bar)
	if not keep.is_empty():
		p = CitizenView.tip_spot(p, at, _tip_box.size, view, keep + [bar] if bar.has_area() else keep)
	if _tip_box.position != p:
		_tip_box.position = p

## The placement tip on screen (empty while hidden).
func tip_rect() -> Rect2:
	return _tip_box.get_global_rect() if _tip_box != null and _tip_box.is_visible_in_tree() else Rect2()

## Where the placement tip goes: below-right of the cursor, kept fully on screen, and never over the
## bottom HUD cluster `hotbar` (near the bottom it sits just above it instead of hanging off the edge).
static func tip_position(at: Vector2, sz: Vector2, view: Vector2, hotbar: Rect2) -> Vector2:
	var m := float(GameTheme.px(2))
	var p := at + Vector2(GameTheme.px(9), GameTheme.px(7))
	if p.y + sz.y > view.y - m:
		p.y = at.y - sz.y - GameTheme.px(4)          # flip above the cursor
	if hotbar.size != Vector2.ZERO and Rect2(p, sz).intersects(hotbar):
		p.y = hotbar.position.y - sz.y - m
	p.x = clampf(p.x, m, maxf(m, view.x - sz.x - m))
	p.y = clampf(p.y, m, maxf(m, view.y - sz.y - m))
	return p

## The bottom HUD cluster the tip must not cover: the hotbar column (item name + slots), the pack box on
## its right and the health bar mirrored on its left (survival HUD, same row as the pack box), and the recent
## strip left of the bar while it shows.
func _hotbar_rect() -> Rect2:
	if _hotbar_col == null or not _hotbar_col.is_visible_in_tree():
		return Rect2()
	var r := _hotbar_col.get_global_rect()
	var pr := pack_box.get_global_rect()
	var cx := r.get_center().x
	r = r.merge(pr).merge(Rect2(Vector2(2.0 * cx - pr.end.x, pr.position.y), pr.size))
	if menu_bar.recent_box.is_visible_in_tree():
		r = r.merge(menu_bar.recent_box.get_global_rect())
	return r

# --- draw cache -------------------------------------------------------------------------------

func _cached_items() -> Array:
	return [_res_bar, _hotbar_col, pack_box, menu_bar.recent_box]

func _setup_cache() -> void:
	_cache_vp = _new_cache_vp("HudCache")
	_cache_vp.size = Vector2i(get_viewport().get_visible_rect().size)
	_cache_view = CacheView.new()
	_cache_view.name = "HudCacheView"
	_cache_view.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_cache_view.set_anchors_preset(Control.PRESET_FULL_RECT)
	_cache_view.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	var m := CanvasItemMaterial.new()
	m.blend_mode = CanvasItemMaterial.BLEND_MODE_PREMULT_ALPHA
	_cache_view.material = m
	_cache_view.tex = _cache_vp.get_texture()
	root.add_child(_cache_view)
	root.move_child(_cache_view, 0)              # under the live panel + tip, like the items it replaces
	get_viewport().size_changed.connect(_on_view_resized)
	for it: CanvasItem in _cached_items():
		_watch(it, mark_dirty)
		it.tree_entered.connect(func(): if cache_on: _attach.call_deferred(it, _cache_vp, true))
	set_cache(true)

func _new_cache_vp(n: String) -> SubViewport:
	var vp := SubViewport.new()
	vp.name = n
	vp.transparent_bg = true
	vp.disable_3d = true
	vp.gui_disable_input = true
	vp.render_target_update_mode = SubViewport.UPDATE_DISABLED
	var mv := get_viewport()
	vp.canvas_item_default_texture_filter = mv.canvas_item_default_texture_filter
	vp.snap_2d_transforms_to_pixel = mv.snap_2d_transforms_to_pixel
	vp.snap_2d_vertices_to_pixel = mv.snap_2d_vertices_to_pixel
	add_child(vp)
	return vp

## Any redraw / move / resize / show-hide below `n` calls `on_change`. Each node is wired once per on_change
## (lane hudfix2): a subtree entering under a watched node reached here twice (its parent's child_entered_tree
## fires before its own children enter, so they came again one by one), and a node re-entering the tree came
## again too; each repeat logged "Signal 'draw' is already connected ... mark_dirty" and stacked one more
## child_entered_tree hook. The everyday case was a tooltip: Godot adds the tooltip popup (a Window holding a
## label) as a child of the hovered control (a resource chip, a menu or recent slot), so every tooltip shown
## logged 3 errors. Windows are skipped altogether: a popup renders itself, never into this cache.
func _watch(n: Node, on_change: Callable) -> void:
	if n is Window or n.get_meta(WATCH_META, Callable()) == on_change:
		return
	n.set_meta(WATCH_META, on_change)
	if n is CanvasItem:
		n.draw.connect(on_change)
		n.visibility_changed.connect(on_change)
		if n is Control:
			n.item_rect_changed.connect(on_change)
	n.child_entered_tree.connect(func(c: Node): _watch(c, on_change); on_change.call())
	for c in n.get_children():
		_watch(c, on_change)

func mark_dirty() -> void:
	_dirty = 2

## Cache on: the items render into their SubViewports. Off: drawn live under root (A/B, pixel checks).
func set_cache(on: bool) -> void:
	cache_on = on
	for it: CanvasItem in _cached_items():
		_attach(it, _cache_vp, on)
	if _extra != null:
		_attach(_extra, _extra_vp, on)
	_cache_view.visible = on
	mark_dirty()
	_extra_dirty = true

func _attach(it: CanvasItem, vp: SubViewport, cached: bool) -> void:
	if not it.is_inside_tree():
		return
	var parent: RID = vp.find_world_2d().canvas if cached else it.get_parent().get_canvas_item()
	RenderingServer.canvas_item_set_parent(it.get_canvas_item(), parent)

func _on_view_resized() -> void:
	_cache_vp.size = Vector2i(get_viewport().get_visible_rect().size)
	_cit_next = 0                        # lane land-card: re-pick the citizens row's full or short form now
	_tick_dirty = 2                      # lane v021-topbar: the strip re-measures at the new ui scale
	mark_dirty()
	_extra_dirty = true
	# v023-topbar: a resize that keeps the ui scale (1024x600 -> 393x852 -> 320x568 are all 1x) never re-ran _layout,
	# so the bar kept its wide-window spot beside the clock card and ran off a phone window's right edge, under the
	# speed badge. Re-fit it now and on the next refresh (root has its new size by then).
	_bar_refit = true
	if _res_bar != null:
		_fit_bar.call_deferred()

## A second, separately cached control under root (main's minimap: its own small SubViewport sized to its
## rect, re-rendered only when it redraws, so its updates never re-render the resource bar and hotbar).
var _extra: Control
var _extra_vp: SubViewport
var _extra_dirty := false
var extra_renders := 0

func cache_extra(c: Control) -> void:
	_extra = c
	_extra_vp = _new_cache_vp("HudCacheExtra")
	_watch(c, func(): _extra_dirty = true)
	c.visibility_changed.connect(_place_panel)     # main hides it under an open building panel: the panel moves up
	c.tree_entered.connect(func(): if cache_on: _attach.call_deferred(c, _extra_vp, true))
	_attach(c, _extra_vp, cache_on)
	_extra_dirty = true

func _update_cache() -> void:
	if not cache_on:
		return
	var redraw := false
	if _dirty > 0:
		_dirty -= 1
		cache_renders += 1
		_cache_vp.render_target_update_mode = SubViewport.UPDATE_ONCE
		redraw = true
	if _extra != null and _extra_dirty:
		_extra_dirty = false
		extra_renders += 1
		var r := _extra.get_global_rect().grow(4.0 * GameTheme.ui_scale).intersection(
			Rect2(Vector2.ZERO, get_viewport().get_visible_rect().size))
		var p := r.position.floor()
		var sz := Vector2i((r.end - p).ceil())
		if sz.x > 0 and sz.y > 0:
			if _extra_vp.size != sz:
				_extra_vp.size = sz
			_extra_vp.canvas_transform = Transform2D(0.0, -p)
			_extra_vp.render_target_update_mode = SubViewport.UPDATE_ONCE
		_cache_view.extra = [_extra_vp.get_texture(), Rect2(p, Vector2(sz))] if _extra.is_visible_in_tree() and sz.x > 0 and sz.y > 0 else []
		redraw = true
	if redraw:
		_cache_view.rects = _cache_rects()
		_cache_view.queue_redraw()

## Screen regions to copy back: the resource bar and the bottom cluster (hotbar column + pack box + recent strip),
## padded for stylebox overhang. Overlapping regions merge (a pixel drawn twice would double its alpha).
func _cache_rects() -> Array:
	var pad := 4.0 * GameTheme.ui_scale
	var view := Rect2(Vector2.ZERO, Vector2(_cache_vp.size))
	var top := _res_bar.get_global_rect().grow(pad) if _res_bar.visible else Rect2()
	var bottom := _hotbar_col.get_global_rect()
	if pack_box.visible:
		bottom = bottom.merge(pack_box.get_global_rect())
	if menu_bar.recent_box.visible:                  # the recent strip, left of the bar on its row
		bottom = bottom.merge(menu_bar.recent_box.get_global_rect())
	bottom = bottom.grow(pad)
	var out: Array = []
	if top.has_area() and top.intersects(bottom):
		out.append(top.merge(bottom).intersection(view))
	else:
		for r: Rect2 in [top, bottom]:
			r = r.intersection(view)
			if r.has_area():
				out.append(r)
	return out
