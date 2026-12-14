extends SceneTree
## Run from cloud_prices.sh. Drive main.tscn with keys and mouse clicks at the real controls.

const QA = preload("res://tools/qa/qa_lib.gd")
const T = preload("res://tests/test_citizens_charter.gd")
const Defs = preload("res://sim/defs.gd")
const DE = preload("res://sim/econ/defs_econ.gd")
const Charter = preload("res://sim/charter.gd")
const Sandbox = preload("res://sim/sandbox.gd")
const HostColony = preload("res://sim/citizens/host_colony.gd")
const EUI = preload("res://ui/econ/econ_ui.gd")

class Errs extends Logger:
	var count := 0
	func _log_error(_f: String, file: String, line: int, code: String, why: String, _e: bool, kind: int,
			_bt: Array[ScriptBacktrace]) -> void:
		if kind == ERROR_TYPE_ERROR or kind == ERROR_TYPE_SCRIPT:
			count += 1
			print("PRICES error %s:%d %s" % [file, line, why if why != "" else code])

var errs := Errs.new()
var qa: QA
var main
var s
var out := "shots"
var tag := "1280x720"
var passed := 0
var failed := 0
var shots := 0

func _initialize() -> void:
	OS.add_logger(errs)
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--out="):
			out = arg.substr(6)
		elif arg.begins_with("--tag="):
			tag = arg.substr(6)
	qa = QA.new(self, out)
	main = load("res://main.tscn").instantiate()
	root.add_child(main)
	qa.main = main
	_run.call_deferred()

func check(ok: bool, what: String, why: String) -> bool:
	if ok:
		passed += 1
		print("PRICES PASS " + what)
	else:
		failed += 1
		print("PRICES FAIL %s: %s" % [what, why])
	return ok

func shot(label: String) -> void:
	await RenderingServer.frame_post_draw
	var img: Image = root.get_texture().get_image()
	var path := out.path_join("prices_%02d_%s_%s.png" % [shots + 1, label, tag])
	if not check(img != null and not img.is_empty() and img.save_png(path) == OK, "save " + label, path):
		return
	shots += 1
	print("PRICES SHOT %s %s" % [path, img.get_size()])
	check("%dx%d" % [img.get_width(), img.get_height()] == tag, "resolution " + tag, str(img.get_size()))

func settle() -> void:
	await qa.wait(0.6)
	await qa.frames(2)

func ff(ticks: int) -> void:
	var until := int(s.tick) + ticks
	while int(s.tick) < until:
		s.paused = false
		for i in mini(900, until - int(s.tick)):
			s.step()
		s.paused = true
		await process_frame
	await settle()

func click(b: BaseButton, what: String) -> bool:
	if b == null or not b.is_visible_in_tree() or b.disabled:
		return check(false, what, "button missing, hidden or disabled")
	await qa.click(b)
	await settle()
	return true

func _run() -> void:
	await qa.frames(30)
	HostColony.jobs_new_worlds = true
	s = T._town(T.SEED)
	HostColony.jobs_new_worlds = false
	var c = s.colony
	if not Charter.hall_done(c):
		c.tech.unlock("civics")
		var p: Vector2i = Sandbox._spot(s, Charter.KIND, c.home)
		var id: int = c.place_checked(Charter.KIND, p.x, p.y)
		if id != 0:
			c.debug_complete(id)
	main._attach(s)
	main._set_zoom(0.75)
	s.paused = true
	await ff(Defs.DAY_TICKS / 4)
	await _exercise()
	check(errs.count == 0, "no script errors", "%d errors" % errs.count)
	print("PRICES SUMMARY pass=%d fail=%d shots=%d" % [passed, failed, shots])
	quit(0 if failed == 0 else 1)

func _government_economy() -> bool:
	await qa.tap(KEY_G)
	await settle()
	var gov = main.cit_ui.gov
	if not check(gov.is_open(), "G opens Government", "window closed"):
		return false
	if not await click(gov.tab_buttons.get("economy"), "Government Economy tab"):
		return false
	return check(gov.current == "economy", "Government Economy tab", "current page " + str(gov.current))

func _sign() -> bool:
	var hall := 0
	for b in s.colony.buildings:
		if String(b.kind) == Charter.KIND and b.done:
			hall = int(b.id)
	if not check(hall != 0, "Town Hall", "no finished hall"):
		return false
	main.select_building(hall)
	await settle()
	for id in ["SignCharter", "ConfirmCharter"]:
		if not await click(qa.node(id, main.hud_colony) as BaseButton, id):
			return false
	await ff(Defs.DAY_TICKS / 4)
	main.deselect()
	return check(Charter.chartered(s.colony), "Sign and Confirm", "charter still unsigned")

func _exercise() -> void:
	var e = main.econ_screen
	var tab := qa.node("Tab_prices", e, false) as Button
	if not await _government_economy():
		return
	# Government itself hides Open before the charter. Never bypass that lock.
	var open: Button = main.cit_ui.gov.econ_open_button
	check(not Charter.chartered(s.colony) and not open.is_visible_in_tree() and tab != null
		and not tab.is_visible_in_tree(), "Tab_prices hidden before charter", "chartered or unlocked early")
	await shot("before_charter")
	await qa.tap(KEY_ESCAPE)
	await settle()
	if not await _sign():
		return
	# Exercise both a partial week and the seven-close cutoff across the three runs.
	await ff(Defs.DAY_TICKS * (8 if tag == "1280x720" else 3))
	var econ = s.colony.econ
	var days := int(econ.h) / DE.HOURS_PER_DAY
	if not check(days >= 3 and econ.market.ph_n >= 3, "daily closes", "only %d days" % days):
		return
	if not await _government_economy() or not await click(open, "Open Economy"):
		return
	if not check(e.is_open() and tab != null and tab.is_visible_in_tree(), "Tab_prices visible", "window or tab hidden"):
		return
	if not await click(tab, "Tab_prices"):
		return
	var page = qa.node("Page_prices", e)
	if not check(e.current == "prices" and page != null, "Tab_prices opens Prices", "current page " + str(e.current)):
		return
	var panel := QA.rect_of(e.panel)
	check(root.get_visible_rect().encloses(panel) and panel.encloses(QA.rect_of(page)),
		"window fits " + tag, "panel %s page %s" % [panel, QA.rect_of(page)])
	await qa.point(Vector2(4, 4))
	await shot("market")
	_check_rows(page, econ.market, days, econ.snapshot())
	await _check_chart(page, econ.market, days, DE.good("food"))
	var scroll := qa.node("PriceScroll", page) as ScrollContainer
	if not check(scroll != null, "scrolling list", "missing scroll area"):
		return
	await qa.wheel(QA.center_of(scroll), false, 16)
	await settle()
	await _check_chart(page, econ.market, days, _last_shown())

## The bottom row of the list (freight has no row until its screens ship).
func _last_shown() -> int:
	var g := DE.G - 1
	while g > 0 and not DE.good_shown(g):
		g -= 1
	return g

func _check_chart(page, market, days: int, g: int) -> void:
	var id := String(DE.GOOD_IDS[g])
	var row := qa.node("Price_" + id, page) as Button
	if not await click(row, id + " row"):
		return
	var chart = qa.node("PriceChart", page)
	var expected := _latest(market, g, mini(days, DE.PH_DAYS))
	expected.reverse()
	check(row.button_pressed and chart != null and chart.series == [expected]
		and page.chart_title.text.begins_with(EUI.good_name(g)), id + " price chart", "wrong selection or closing series")
	await shot(id + "_chart")

## Read backwards directly from the sim, independently of the page's history and averaging helpers.
func _latest(market, g: int, count: int) -> Array:
	var values: Array = []
	var slot := int(market.ph_head)
	for i in mini(count, int(market.ph_n)):
		slot -= 1
		if slot < 0:
			slot = DE.PH_DAYS - 1
		values.append(int(market.ph[slot * DE.G + g]))
	return values

func _check_rows(page, market, days: int, snap: Dictionary) -> void:
	var count: int = page.find_children("Price_*", "Button", true, false).size()
	check(count == DE.G, "all goods", "found %d rows" % count)
	for g in DE.G:
		var id := String(DE.GOOD_IDS[g])
		var row := qa.node("Price_" + id, page) as Button
		if not check(row != null, id + " row", "missing"):
			continue
		if not DE.good_shown(g):
			check(not row.visible, id + " row hidden", "a good with no screens yet is listed")
			continue
		var now := qa.node("Now", row) as Label
		var avg := qa.node("Average", row) as Label
		var want := EUI.money(snap, market.price(g))
		check(now != null and now.text == want, id + " Now", "expected %s, got %s" % [want, now.text if now else "missing"])
		var values := _latest(market, g, mini(7, days))
		var total := 0
		for value in values:
			total += int(value)
		want = EUI.money(snap, total / values.size())
		check(avg != null and avg.text == want, id + " 7-day avg", "expected %s, got %s" % [want, avg.text if avg else "missing"])
		check(QA.rect_of(row).grow(1).encloses(QA.rect_of(row.get_child(0))), id + " fits", "columns extend past row")
