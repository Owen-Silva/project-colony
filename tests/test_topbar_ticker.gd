extends RefCounted
## Lane v021-topbar (Owen 12-11: "this top is way to cluttered"): the top bar is a slim ticker row + a people row.
## Ticker: the goods the colony has held scroll right to left; shortages pin at the left end in red and never
## scroll; hover pauses; a click drops the full grid (Esc or a second click folds it); once the exchange is open the
## largest listed companies' prices scroll too, with an up / down mark since yesterday's close. People row: the jobs
## world's "N people · N working · N looking · N home", approval and storage; families / stores are its hover.

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const UiApi = preload("res://sim/citizens/ui_api.gd")
const HostColony = preload("res://sim/citizens/host_colony.gd")
const ColonyHud = preload("res://ui/colony_hud.gd")
const GameTheme = preload("res://ui/game_theme.gd")
const PixelFont = preload("res://ui/theme/pixel_font.gd")
const Inventory = preload("res://ui/inventory.gd")

const SEED := 4242
const R = Defs.Res

## The exchange's fields the ticker reads (sim/econ/exchange.gd), nothing else.
class FakeExchange extends RefCounted:
	var is_open := false
	var sym: Array = ["", "MILL", "BAKE", "IRON"]
	var px := PackedInt64Array([0, 12500, 8000, 40000])
	var pxc := PackedInt64Array([0, 12000, 8200, 40000])
	var sh := PackedInt64Array([0, 1000, 500, 4000])
	func open() -> bool:
		return is_open
	func listed_ids() -> PackedInt32Array:
		return PackedInt32Array([1, 2, 3]) if is_open else PackedInt32Array()

class FakeEcon extends RefCounted:
	var exchange = FakeExchange.new()

static func _sim(citizens := false, jobs := false):
	Sim.citizens_new_worlds = citizens
	HostColony.jobs_new_worlds = jobs
	var s = Sim.new()
	s.new_game(SEED)
	Sim.citizens_new_worlds = false
	HostColony.jobs_new_worlds = false
	if jobs and not UiApi.jobs_on(s):
		HostColony.jobs_after_load(s, true)
	return s

static func _hud(t):
	var hud = ColonyHud.new()
	t.root.add_child(hud)
	return hud

## A refresh that re-reads everything now (the ticker and the people row poll every 500 ms).
static func _refresh(hud, s) -> void:
	hud._tick_next = 0
	hud._cit_next = 0
	hud._people_next = 0
	hud.refresh(s, 0)
	_sort(hud)

## Scene tests run inside one frame: lay the containers out by hand (as test_hudfix2) so the ticker's window has its
## size (the slot's item_rect_changed places the live view).
static func _sort(n: Node) -> void:
	if n is Container:
		n.notification(Container.NOTIFICATION_SORT_CHILDREN)
	for c in n.get_children():
		_sort(c)

## A fresh colony holding only the 4 basics (nothing else seen yet).
static func _plenty(s, n := 50) -> void:
	for r in Defs.RES_COUNT:
		s.colony.stock[r] = 0
	for r in ColonyHud.BASIC_RES:
		s.colony.stock[r] = n

func test_topbar_glyphs(t) -> void:
	var p := PackedInt32Array([408, 257, 3, 51, 97])
	for line: String in [ColonyHud.people_text(p, true), "Approval 75", "58.2k / 82k", "FULL  Hungry 80%", "+2",
			ColonyHud.TICK_TIP, "MILL 12.50", "Storage 58,210 / 82,000"]:
		for ch in line.replace("\n", ""):
			t.check(PixelFont.GLYPHS.has(ch) or PixelFont.EXTRA.has(ch), "glyph '%s' missing (%s)" % [ch, line])

func test_topbar_people_text(t) -> void:
	var p := PackedInt32Array([408, 257, 0, 51, 100])
	t.check(ColonyHud.people_text(p, true) == "408 people · 257 working · 51 looking · 100 home",
		"compact, no school: '%s'" % ColonyHud.people_text(p, true))
	p[2] = 12
	t.check(ColonyHud.people_text(p, true) == "408 people · 257 working · 12 school\n51 looking · 100 home",
		"compact, school (too wide for one line: two): '%s'" % ColonyHud.people_text(p, true))
	p = PackedInt32Array([1408, 1257, 0, 151, 1100])
	t.check(ColonyHud.people_text(p, true) == "1408 people · 1257 working\n151 looking · 1100 home",
		"compact, big town, no school: '%s'" % ColonyHud.people_text(p, true))
	p = PackedInt32Array([24, 15, 0, 3, 4])
	t.check(not ColonyHud.people_text(p, true).contains("\n"), "a short line stays one line: '%s'" % ColonyHud.people_text(p, true))
	t.check(ColonyHud.people_text(PackedInt32Array([408, 257, 0, 51, 100])).begins_with("408 people: 257 working"), "full form kept: '%s'" % ColonyHud.people_text(PackedInt32Array([408, 257, 0, 51, 100])))

## A young colony: the 4 basics only; a never-held good stays off the ticker until the colony first holds some.
func scene_test_topbar_unseen_hidden(t) -> void:
	var s = _sim()
	_plenty(s)
	var hud = _hud(t)
	_refresh(hud, s)
	t.check(hud.tick_shown == [R.LOGS, R.STONE, R.FOOD, R.PLANKS], "young colony scrolls the basics: %s" % [hud.tick_shown])
	t.check(not hud._tick_items[R.COAL][0].visible, "coal on the ticker before the colony ever had any")
	t.check(not hud.grid_open() and hud._res_bar.visible, "grid closed, bar up")
	s.colony.stock[R.COAL] = 5
	_refresh(hud, s)
	t.check(hud.tick_shown.has(R.COAL) and hud._tick_items[R.COAL][1].text == "5", "coal joins once held: %s" % [hud.tick_shown])
	s.colony.stock[R.COAL] = 0
	_refresh(hud, s)
	t.check(hud.tick_shown.has(R.COAL), "a good once held stays (at 0, dimmed)")
	t.check(hud._tick_items[R.COAL][0].modulate.a < 1.0, "coal at 0 not dimmed")
	t.check(not hud.pinned.has(R.COAL), "a later good at 0 is not a shortage pin")
	hud.queue_free()

## Shortages pin at the left end in red and leave the scroll.
func scene_test_topbar_shortage_pinned_red(t) -> void:
	var s = _sim()
	_plenty(s)
	s.colony.stock[R.PLANKS] = 0
	var hud = _hud(t)
	_refresh(hud, s)
	t.check(hud.pinned.is_empty(), "a basic never held (planks at landing) is no shortage: %s" % [hud.pinned])
	t.check(hud.tick_shown.has(R.PLANKS), "never-held basic still scrolls (dimmed)")
	s.colony.stock[R.STONE] = 0              # held 50, now out
	_refresh(hud, s)
	t.check(hud.pinned == [R.STONE], "stone out = pinned: %s" % [hud.pinned])
	t.check(not hud.tick_shown.has(R.STONE), "a pinned good still scrolls")
	t.check(hud._pin_box.visible and hud._pins[0][0].visible and hud._pins[0][1].texture == Inventory.good_icon(R.STONE),
		"pin chip not up with the stone icon")
	var col: Color = hud._pins[0][2].get_theme_color("font_color")
	t.check(col.r > 0.6 and col.g < 0.3 and col.b < 0.3, "pin count not red: %s" % col)
	t.check(hud._pin_box.get_index() < hud._tick_slot.get_index(), "pins not left of the scroll")
	# lane v021-govfix F4: a divider ends the pin box, so a gap + line separates the pins from the scrolling window.
	t.check(hud._pin_div != null and hud._pin_div.get_parent() == hud._pin_box
		and hud._pin_div.get_index() == hud._pin_box.get_child_count() - 1 and hud._pin_div.visible,
		"pin divider missing or not last in the pin box")
	t.check(hud._tick_row.tooltip_text.contains("Stone"), "row hover does not name the shortage: '%s'" % hud._tick_row.tooltip_text)
	# food under a meal for everyone pins food
	s.colony.stock[R.FOOD] = 0
	for r in Defs.FOOD_EAT_ORDER:
		s.colony.stock[r] = 0
	_refresh(hud, s)
	t.check(hud.pinned.has(R.FOOD) and hud.pinned.has(R.STONE), "food out + stone out: %s" % [hud.pinned])
	s.colony.stock[R.STONE] = 50
	s.colony.stock[R.FOOD] = 500
	_refresh(hud, s)
	t.check(hud.pinned.is_empty() and not hud._pin_box.visible, "restocked: pins gone (%s)" % [hud.pinned])
	t.check(hud.tick_shown.has(R.STONE) and hud.tick_shown.has(R.FOOD), "restocked goods scroll again")
	hud.queue_free()

## Hover pauses the scroll; the strip re-renders only on a change, never per frame.
func scene_test_topbar_hover_pauses(t) -> void:
	var s = _sim()
	for r in Defs.RES_COUNT:
		s.colony.stock[r] = 12345        # every good seen: wider than the window, so it scrolls
	var hud = _hud(t)
	_refresh(hud, s)
	for i in 3:
		hud._process(0.016)
	var v = hud._tick_view
	t.check(v.content_w > v.size.x and v.scrolls(), "all goods should be wider than the window (%.0f vs %.0f)" % [v.content_w, v.size.x])
	var r0: int = hud.tick_renders
	var o0: float = v.off
	for i in 30:
		hud._process(0.05)
	t.check(v.off != o0, "not scrolling (off %.2f)" % v.off)
	t.check(hud.tick_renders == r0, "strip re-rendered while only scrolling (%d -> %d)" % [r0, hud.tick_renders])
	hud._tick_row.mouse_entered.emit()
	t.check(hud.tick_paused(), "hover did not pause")
	t.check(v.at_rest() and v.off == v.stops[v.stop_i], "hover starts on a whole good")
	var width: float = hud._tick_slot.size.x
	hud._tick_slot.size.x = v.stops[1] + 1.0
	t.check(v.shown_w == v.stops[1] - v.gap, "a narrower slot leaves out the partial second good")
	hud._tick_slot.size.x = width
	t.check(v.shown_w > v.stops[1] and v.shown_w <= width, "whole goods fill the wider slot again")
	var o1: float = v.off
	for i in 10:
		hud._process(0.05)
	t.check(v.off == o1, "scrolled under the mouse (%.2f -> %.2f)" % [o1, v.off])
	hud._tick_row.mouse_exited.emit()
	for i in 10:
		hud._process(0.05)
	t.check(v.off != o1, "did not resume after the mouse left")
	_refresh(hud, s)                        # nothing changed: no re-render
	hud._process(0.016)
	t.check(hud.tick_renders == r0, "an unchanged poll re-rendered the strip")
	s.colony.stock[R.LOGS] = 99
	_refresh(hud, s)
	hud._process(0.016)
	t.check(hud.tick_renders > r0, "a changed count did not re-render the strip")
	hud.queue_free()

## Lane nits-1224 (look-1223 #24): half goods showed at both ends of the strip while it moved. At every offset of the
## loop the part drawn starts on a good's left edge, ends on a good's right edge and stays inside the window.
func scene_test_topbar_moving_strip_shows_whole_goods(t) -> void:
	var s = _sim()
	for r in Defs.RES_COUNT:
		s.colony.stock[r] = 12345
	var hud = _hud(t)
	_refresh(hud, s)
	for i in 3:
		hud._process(0.016)
	var v = hud._tick_view
	t.check(v.scrolls() and v.stops.size() > 4, "all goods should be wider than the window")
	t.check(v.has_method("whole_span"), "the strip knows which goods fit whole")
	if not v.has_method("whole_span"):
		hud.queue_free()
		return
	var bad := 0
	var least := INF
	var o := 0.0
	while o < v.loop_w:
		v.off = o
		var span: Vector2 = v.whole_span()
		var from := fposmod(o + span.x, v.loop_w)
		var to := fposmod(o + span.y + v.gap, v.loop_w)
		var starts := false
		var ends := false
		for x: float in v.stops:
			starts = starts or absf(x - from) < 0.5
			ends = ends or absf(x - to) < 0.5 or absf(x + v.loop_w - to) < 0.5
		if not starts or not ends or span.x < 0.0 or span.y > v.size.x:
			bad += 1
		least = minf(least, span.y - span.x)
		o += 1.0
	t.check(bad == 0, "%d of %d offsets cut a good" % [bad, int(v.loop_w)])
	t.check(least > v.size.x * 0.4, "the window never runs nearly empty (least %.0f of %.0f px)" % [least, v.size.x])
	hud.queue_free()

## Click opens the full grid under the bar; a second click or Esc folds it.
func scene_test_topbar_click_opens_grid(t) -> void:
	var s = _sim()
	_plenty(s)
	var hud = _hud(t)
	_refresh(hud, s)
	var h0: float = hud._res_bar.get_combined_minimum_size().y
	var click := InputEventMouseButton.new()
	click.button_index = MOUSE_BUTTON_LEFT
	click.pressed = true
	hud._tick_row.gui_input.emit(click)
	t.check(hud.grid_open(), "click did not open the grid")
	t.check(hud._res_bar.get_combined_minimum_size().y > h0, "bar did not grow for the grid")
	t.check(hud._res_chips[R.LOGS].visible and hud._res_counts[R.LOGS].text == "50", "grid chip: '%s'" % hud._res_counts[R.LOGS].text)
	t.check(hud.tick_paused(), "ticker scrolls under the open grid")
	hud._tick_row.gui_input.emit(click)
	t.check(not hud.grid_open(), "second click did not close the grid")
	hud._tick_row.gui_input.emit(click)
	var esc := InputEventKey.new()
	esc.keycode = KEY_ESCAPE
	esc.pressed = true
	hud._input(esc)
	t.check(not hud.grid_open(), "Esc did not close the grid")
	hud._input(esc)                          # closed: Esc passes through (the pause menu's)
	t.check(not hud.grid_open(), "Esc reopened")
	hud.queue_free()

## Share prices appear only once the exchange is open, each with its mark since yesterday's close.
func scene_test_topbar_exchange_prices(t) -> void:
	var s = _sim()
	_plenty(s)
	var hud = _hud(t)
	_refresh(hud, s)
	t.check(hud.tick_quotes.is_empty(), "prices with no economy")
	var e := FakeEcon.new()
	var keep = s.colony.econ
	s.colony.econ = e
	_refresh(hud, s)
	t.check(hud.tick_quotes.is_empty() and not hud._tick_stocks[0][0].visible, "prices before the exchange opened")
	e.exchange.is_open = true
	_refresh(hud, s)
	t.check(hud.tick_quotes.size() == 3, "3 listed, got %s" % [hud.tick_quotes])
	if hud.tick_quotes.size() == 3:
		t.check(hud.tick_quotes[0][0] == "IRON" and hud.tick_quotes[1][0] == "MILL" and hud.tick_quotes[2][0] == "BAKE",
			"largest market value first: %s" % [hud.tick_quotes])
		t.check(hud._tick_stocks[0][0].visible and hud._tick_stocks[0][1].text.begins_with("IRON "), "IRON item: '%s'" % hud._tick_stocks[0][1].text)
		t.check(hud._tick_stocks[0][2].dir == 0 and hud._tick_stocks[1][2].dir == 1 and hud._tick_stocks[2][2].dir == -1,
			"marks flat / up / down: %d %d %d" % [hud._tick_stocks[0][2].dir, hud._tick_stocks[1][2].dir, hud._tick_stocks[2][2].dir])
		t.check(not hud._tick_stocks[3][0].visible, "a 4th stock slot shown with 3 listed")
	s.colony.econ = keep
	hud.queue_free()

## The jobs world's people row: short text, approval, storage bar; families + stores on hover. Jobs off: the old line.
func scene_test_topbar_people_row(t) -> void:
	var s = _sim(true, true)
	t.check(UiApi.jobs_on(s), "test setup: jobs on")
	var hud = _hud(t)
	_refresh(hud, s)
	var p: PackedInt32Array = UiApi.people_parts(s)
	t.check(hud.res_label.text == ColonyHud.people_text(p, true), "people row: '%s'" % hud.res_label.text)
	t.check(hud.res_label.text.contains(" people · ") and hud.res_label.text.contains(" working") and hud.res_label.text.contains(" home"),
		"people row words: '%s'" % hud.res_label.text)
	t.check(hud.res_label.tooltip_text == ColonyHud.people_tip(p), "people hover names each group")
	t.check(hud._store_bar.visible and hud._store_label.visible, "storage bar not on the row")
	t.check(hud._info_row.visible and hud._store_bar.get_parent() == hud._info_row, "storage / approval row not up")
	_check_bar_clear(t, hud, "jobs world")
	t.check(int(hud._store_bar.max_value) == maxi(1, s.colony.capacity()) and int(hud._store_bar.value) == s.colony.stock_total(),
		"storage bar %d / %d" % [hud._store_bar.value, hud._store_bar.max_value])
	t.check(hud._store_label.text.contains(" / "), "storage numbers: '%s'" % hud._store_label.text)
	t.check(hud._store_label.tooltip_text.begins_with("Storage "), "storage hover: '%s'" % hud._store_label.tooltip_text)
	var fams: int = UiApi.family_ids(s).size()
	if fams > 0:
		t.check(hud.cit_label.visible and hud.cit_label.text == "Approval %d" % UiApi.approval(s), "approval: '%s'" % hud.cit_label.text)
		t.check(hud.cit_label.tooltip_text == ColonyHud.cit_text(s), "approval hover = families + stores: '%s'" % hud.cit_label.tooltip_text)
		t.check(hud._store_label.tooltip_text.contains("Public stores"), "storage hover lacks the stores split")
	t.check(not hud.res_label.text.contains("families") and not hud.res_label.text.contains("Family stores"),
		"families / stores still on the row itself")
	# full storage: FULL in red on the row
	for r in Defs.RES_COUNT:
		s.colony.stock[r] = 0
	s.colony.stock[R.LOGS] = s.colony.capacity()
	_refresh(hud, s)
	if s.colony.storage_free() <= 0:
		t.check(hud._alert_label.visible and hud._alert_label.text.begins_with("FULL"), "FULL alert: '%s'" % hud._alert_label.text)
	hud.queue_free()
	# jobs off: the colonists / storage line exactly as before, no storage bar
	var s2 = _sim()
	var h2 = _hud(t)
	_refresh(h2, s2)
	var c = s2.colony
	t.check(h2.res_label.text == ColonyHud.status_text(c, ColonyHud.idle_parts(c)), "jobs off: '%s'" % h2.res_label.text)
	t.check(not h2._store_bar.visible and not h2.cit_label.visible, "jobs off: storage bar / approval shown")
	t.check(not h2._info_row.visible, "jobs off: an empty third row is up")
	t.check(h2.res_label.text.contains("\nStorage "), "jobs off: colonists / storage on two lines: '%s'" % h2.res_label.text)
	h2.queue_free()

## The bar no longer grows with the goods: every good held is still one ticker row, as wide as a young colony's.
func scene_test_topbar_width_fixed(t) -> void:
	var s = _sim()
	_plenty(s)
	var hud = _hud(t)
	_refresh(hud, s)
	hud._process(0.016)
	hud._process(0.016)
	_sort(hud)
	var w0: float = hud._tick_row.get_combined_minimum_size().x
	var h0: float = hud._tick_row.get_combined_minimum_size().y
	for r in Defs.RES_COUNT:
		s.colony.stock[r] = 1234
	_refresh(hud, s)
	hud._process(0.016)
	hud._process(0.016)
	_sort(hud)
	var sz: Vector2 = hud._tick_row.get_combined_minimum_size()
	t.check(hud.tick_shown.size() == Defs.RES_COUNT, "all goods on the ticker (%d)" % hud.tick_shown.size())
	t.check(absf(sz.y - h0) < 1.0, "ticker row grew taller with the goods (%.0f -> %.0f)" % [h0, sz.y])
	t.check(absf(sz.x - w0) < 1.0, "ticker row grew wider with the goods (%.0f -> %.0f)" % [w0, sz.x])
	t.check(not hud.grid_open(), "grid opened by itself")
	_check_bar_clear(t, hud, "every good held")
	hud.queue_free()

## G8 (lane v021-topbar): the bar sits right of the clock card and ends left of the building panel's column
## (441 art px at 720p and 1080p; the badge / minimap are further right).
static func _check_bar_clear(t, hud, what: String) -> void:
	var k := GameTheme.ui_scale
	var x: float = hud._res_bar.position.x
	var w: float = hud._res_bar.get_combined_minimum_size().x
	t.check(absf(x - ColonyHud.BAR_X * k) < 0.5, "%s: bar left edge %.0f, want %d (right of the clock card)" % [what, x, ColonyHud.BAR_X * k])
	t.check(x + w <= 436 * k, "%s: bar ends at %.0f art px, into the panel column (441)" % [what, (x + w) / k])
