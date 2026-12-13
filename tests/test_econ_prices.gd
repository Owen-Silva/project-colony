extends RefCounted

const Prices = preload("res://ui/econ/page_prices.gd")
const EconScreen = preload("res://ui/econ/econ_screen.gd")
const EUI = preload("res://ui/econ/econ_ui.gd")
const DE = preload("res://sim/econ/defs_econ.gd")
const Fake = preload("res://tools/econ_ui_fake.gd")

func _short_history(g: int) -> Dictionary:
	var ph := PackedInt64Array()
	ph.resize(DE.PH_DAYS * DE.G)
	ph[g] = 9000  # charter quote, before the first close
	ph[DE.G + g] = 700
	ph[2 * DE.G + g] = 1100
	ph[3 * DE.G + g] = 1200
	return {"ph": ph, "ph_head": 4, "ph_n": 4}

func test_econ_prices_short_week(t) -> void:
	var g := DE.good("bread")
	var history := _short_history(g)
	var week := Prices.closes(history, 3, g, 7)
	t.check(week == [700, 1100, 1200], "three completed days exclude the charter quote")
	t.check(Prices.average(week) == 1000.0, "divide by three for a short week")
	t.check(Prices.trend_bp(1200, Prices.average(week)) == 2000, "20% above average")
	t.check(Prices.trend_bp(1000, 1000.0) == 0, "steady at the average")
	t.check(Prices.trend_bp(1001, Prices.average([1000, 1001])) == 5, "trend keeps fractional mills")
	history.ph_head = 1
	history.ph_n = 1
	var empty := Prices.closes(history, 0, g, 7)
	t.check(empty.is_empty() and Prices.average(empty) == 0.0, "no daily closes on charter day")
	t.check(Prices.trend_bp(9000, 0.0) == 0, "no division by zero before the first close")

func test_econ_prices_wrapped_week(t) -> void:
	var g := DE.G - 1
	var ph := PackedInt64Array()
	ph.resize(DE.PH_DAYS * DE.G)
	ph.fill(9900)
	# With slot 2 due next, the last seven closes occupy slots 27..31, 0 and 1.
	for i in 5:
		ph[(DE.PH_DAYS - 5 + i) * DE.G + g] = 1300 - 100 * i
	ph[g] = 800
	ph[DE.G + g] = 700
	var history := {"ph": ph, "ph_head": 2, "ph_n": DE.PH_DAYS}
	var week := Prices.closes(history, 33, g, 7)
	t.check(week == [1300, 1200, 1100, 1000, 900, 800, 700], "week crosses the end of the ring")
	t.check(Prices.average(week) == 1000.0, "only the latest seven closes count")
	t.check(Prices.trend_bp(700, Prices.average(week)) == -3000, "30% below average")
	var series := Prices.closes(history, 33, g)
	t.check(series.size() == DE.PH_DAYS and series.front() == 9900 and series.back() == 700,
		"the whole chart runs from oldest to newest")

func test_econ_prices_tab_and_rows(t) -> void:
	var screen := EconScreen.new()
	screen.use_fake(Fake.unchartered())
	screen.open()
	t.check(not EUI.tab_has_content({}, "prices") and not screen.tab_shown("prices"), "hidden before charter")
	var snap := Fake.make("early")
	snap.day = 3
	snap.market.merge(_short_history(0))
	snap.market.price[0] = 1200
	snap.market.sold_d = [12]
	screen.use_fake(snap)
	t.check(EUI.tab_has_content({"chartered": true}, "prices") and screen.tab_shown("prices"), "shown at charter")
	screen.tab_buttons.prices.pressed.emit()
	var page = screen.pages.prices
	t.check(page.find_children("Price_*", "Button", true, false).size() == DE.GOOD_IDS.size(), "one row per good")
	for g in DE.G:
		t.check(String(page.rows[g].button.name) == "Price_" + String(DE.GOOD_IDS[g]), "goods order at %d" % g)
	var row = page.rows[0]
	t.check(row.now.text == "1.20 VEL" and row.avg.text == "1.00 VEL" and page.avg_header.text.contains("3 days"),
		"short week and current price in the local currency")
	t.check(row.trend.text == "20%" and row.arrow.dir == 1 and row.today.text == "12", "trend and sales today")
	var next := snap.duplicate(true)
	next.market.sold_d[0] = 15
	screen.use_fake(next)
	t.check(row.button == page.rows[0].button and row.today.text == "15", "running sales update in place")
	next = next.duplicate(true)
	next.day = 4
	next.market.ph[4 * DE.G] = 1400
	next.market.ph_head = 5
	next.market.ph_n = 5
	next.market.price[0] = 1400
	screen.use_fake(next)
	t.check(row.button == page.rows[0].button and row.avg.text == "1.10 VEL", "new close reuses the row")
	screen.free()
