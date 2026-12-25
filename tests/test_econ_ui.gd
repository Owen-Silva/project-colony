extends RefCounted
## Economy screens (lane econui): every page builds from every fake snapshot (tools/econ_ui_fake.gd) without errors
## and fits 1280x720 and 1920x1080; every page's controls emit the right, valid Command dicts (each page lists its
## own actions in test_actions(): {name, scenario, do: Callable, expect: [{type, field: value...}]}); locked levers
## name the official and the take-back flow sends fire_official then the command; closed screens do no work;
## open screens rewrite a page only when the snapshot instance changes; charts redraw only on new data.

const EconScreen = preload("res://ui/econ/econ_screen.gd")
const EconChart = preload("res://ui/econ/econ_chart.gd")
const EconPage = preload("res://ui/econ/econ_page.gd")
const EUI = preload("res://ui/econ/econ_ui.gd")
const Fake = preload("res://tools/econ_ui_fake.gd")
const GameTheme = preload("res://ui/game_theme.gd")
const DE = preload("res://sim/econ/defs_econ.gd")
const CE = preload("res://sim/econ/commands_econ.gd")
const CmdCheck = preload("res://sim/cmd_check.gd")

const Econ = preload("res://sim/econ/econ.gd")
const Host = preload("res://sim/econ/host_stub.gd")
const MenuRegistry = preload("res://ui/menu_registry.gd")

## Stand-in for the game's Sim once L1b lands: .tick and .colony.econ (the real facade).
class LiveColony extends RefCounted:
	var econ
class LiveSim extends RefCounted:
	var colony := LiveColony.new()
	var tick := 0
	var day := 14            # the world's Day N (sim.gd `day`), shown next to the charter calendar
	var day_time := 0        # ... and the ticks into it (the Day GDP's first full year ends on)

const SECTION8 := ["chartered", "h", "day", "quarter", "year", "hour_of_day", "currency", "ind", "ledger", "market", "hh",
	"labor", "stats", "firms", "bank", "construction", "gov", "contracts", "news", "exch", "cur", "officials"]

func _screen(t, scenario: String):
	var s = EconScreen.new()
	if t != null and "root" in t and t.root != null:
		t.root.add_child(s)
	s.use_fake(Fake.make(scenario))
	return s

func _free(s) -> void:
	if s.get_parent() != null:
		s.get_parent().remove_child(s)
	s.free()

# --- Fake snapshots -------------------------------------------------------------------------------------------

func test_econ_ui_fakes_have_section8_shape(t) -> void:
	for sc in Fake.SCENARIOS:
		var s: Dictionary = Fake.make(sc)
		for k in SECTION8:
			t.check(s.has(k), "%s: snapshot lacks %s" % [sc, k])
		for k in DE.IND_IDS:
			t.check((s.ind as Dictionary).has(k), "%s: ind lacks %s" % [sc, k])
		for k in ["fid", "kind", "status", "level", "cash", "debt"]:
			t.check((s.firms[k] as Array).size() == (s.firms.fid as Array).size(), "%s: firms.%s not parallel" % [sc, k])
		t.check((s.officials.roles as Array).size() == DE.ROLE_COUNT, "%s: one officials row per role" % sc)
		t.check(Fake.make(sc).hash() == s.hash(), "%s: fake is deterministic" % sc)

func test_econ_ui_number_text(t) -> void:
	t.check(EUI.num(1234567) == "1,234,567", "num: " + EUI.num(1234567))
	t.check(EUI.num(-1200) == "-1,200", "num neg: " + EUI.num(-1200))
	t.check(EUI.pct(1250) == "12.5%" and EUI.pct(1200) == "12%" and EUI.pct(-80) == "-0.8%", "pct")
	t.check(EUI.pct_signed(120) == "+1.2%", "pct_signed: " + EUI.pct_signed(120))
	var s := {"currency": {"name": "Veloran", "symbol": "VEL"}}
	t.check(EUI.money(s, 12340) == "12.34 VEL", "small money: " + EUI.money(s, 12340))
	t.check(EUI.money(s, 384000000) == "384,000 VEL", "big money: " + EUI.money(s, 384000000))
	t.check(EUI.money_short(s, 4200000000) == "4.2M VEL", "short money: " + EUI.money_short(s, 4200000000))

## Lane v024-simp: more staff than posts never reads "Staff 9 of 8 posts".
func test_econ_ui_staff_over_posts(t) -> void:
	var PB = load("res://ui/econ/page_business.gd")
	t.check(PB.staff_words(9, 8) == "9 staff, 8 posts (1 over)", "over: " + PB.staff_words(9, 8))
	t.check(PB.staff_words(7, 8) == "Staff 7 of 8 posts", "under: " + PB.staff_words(7, 8))

func test_econ_ui_cause_text(t) -> void:
	t.check(EUI.CAUSE_TEXT.size() == DE.CAUSE_COUNT and EUI.cause_text(DE.Cause.SENTIMENT) == "market mood"
		and EUI.cause_text(DE.Cause.DEFICIT) == "a budget deficit", "news and tooltips name every cause")

func scene_test_exchange_four_letter_symbols(t) -> void:
	var page = load("res://ui/econ/page_exchange.gd").new()
	var keep := GameTheme.ui_scale
	for k in [2, 3]:
		GameTheme.ui_scale = k
		var list := VBoxContainer.new()
		list.theme = GameTheme.get_theme(k)
		t.root.add_child(list)
		var row: Dictionary = page._make_row(1, list)
		var sym: Label = row.cells[0]
		sym.text = "WWWW"
		var font := sym.get_theme_font(&"font")
		var needed := font.get_string_size(sym.text, HORIZONTAL_ALIGNMENT_LEFT, -1, sym.get_theme_font_size(&"font_size"))
		t.check(sym.custom_minimum_size.x >= needed.x, "scale %d: four wide capitals fit the symbol cell" % k)
		list.free()
	GameTheme.ui_scale = keep
	page.free()

## v021-simp-econ: Exchange / Businesses / Officials only once they hold something; every other page always.
func test_econ_ui_tabs_only_with_content(t) -> void:
	var empty := {"exch": {"open": true, "stocks": [], "listed": 0}, "firms": {"status": [DE.FS_FREE, DE.FS_FREE]},
		"officials": {"roles": [{"filled": false}], "candidates": []}}
	for id in EUI.CONTENT_TABS:
		t.check(not EUI.tab_has_content(empty, id), "%s hidden with nothing in it" % id)
	for id in ["overview", "levers", "contracts", "news"]:
		t.check(EUI.tab_has_content(empty, id), "%s always shown" % id)
	t.check(not EUI.tab_has_content({"exch": {"open": false, "listed": 3}}, "exchange"), "a shut exchange hides the tab")
	t.check(EUI.tab_has_content({"exch": {"open": true, "listed": 1}}, "exchange"), "one listing shows Exchange")
	t.check(EUI.tab_has_content({"firms": {"status": [DE.FS_FREE, DE.FS_ACTIVE]}}, "business"), "one company shows Businesses")
	t.check(EUI.tab_has_content({"officials": {"roles": [{"filled": true}], "candidates": []}}, "officials"),
		"an official in office shows Officials")
	t.check(EUI.tab_has_content({"officials": {"roles": [], "candidates": [{"name": "A"}]}}, "officials"),
		"a candidate to hire shows Officials (its Hire button is the only way to the first official)")
	t.check(not EUI.tab_has_content({}, "business"), "no snapshot: hidden")
	# lane simp-a: Freight waits for a carrier, a line or a booking; meanwhile the advisor says when it opens.
	var fr0 := {"chartered": true, "freight": {"shown": true, "companies": [], "lines": [], "open_bookings": 0}}
	t.check(not EUI.tab_has_content(fr0, "freight") and EUI.freight_later(fr0) == EUI.FREIGHT_LATER, "empty freight: hidden, advisor says when")
	var fr1 := {"chartered": true, "freight": {"shown": true, "companies": [], "lines": [{"id": 0}], "open_bookings": 0}}
	t.check(EUI.tab_has_content(fr1, "freight") and EUI.freight_later(fr1) == "", "one line shows Freight")
	t.check(not EUI.tab_has_content({"chartered": true, "freight": {"shown": false, "lines": [{"id": 0}]}}, "freight"),
		"freight off in this build: hidden")
	var s = _screen(t, "boom")
	s.open(null)
	for id in EUI.CONTENT_TABS:
		t.check(s.tab_shown(id) == EUI.tab_has_content(s._snap, id), "%s tab follows its content (boom)" % id)
	t.check(s.current == "overview", "opens on Overview (%s)" % s.current)
	var first = s.pages.overview.get_child(0) if s.pages.overview.get_child_count() > 0 else null
	t.check(first != null and String(first.name) == "Advisor", "the Advisor line leads Overview (%s)" % (first.name if first != null else "none"))
	_free(s)

func test_econ_ui_lever_owner_from_snapshot(t) -> void:
	var s: Dictionary = Fake.make("crash")       # governor, finance, works, labour filled
	var own := EUI.lever_owner_snap(s, CE.set_rate(0, 500))
	t.check(own.get("role_id", "") == "governor" and String(own.get("official", "")) != "", "rate run by the governor: %s" % own)
	t.check(not EUI.lever_owner_snap(s, CE.set_tax(0, "income", 0, 900)).is_empty(), "tax run by finance")
	t.check(EUI.lever_owner_snap(s, CE.set_subsidy(0, "bread", 500)).is_empty(), "subsidy is the player's (industry vacant)")
	t.check(EUI.lever_owner_snap(s, CE.fire_official(0, "governor")).is_empty(), "officials commands are always the player's")
	var b: Dictionary = Fake.make("big")          # food minister filled: owns food-chain reserves only
	t.check(not EUI.lever_owner_snap(b, CE.set_reserve(0, "food", 10)).is_empty(), "food reserve run by the food minister")
	t.check(EUI.lever_owner_snap(b, CE.set_reserve(0, "planks", 10)).is_empty(), "plank reserve is the player's")

# --- Building, fitting, drawing -----------------------------------------------------------------------------------

func scene_test_econ_ui_every_page_builds_from_every_fake(t) -> void:
	var s = _screen(t, "early")
	s.open(null)
	for sc in Fake.SCENARIOS:
		s.use_fake(Fake.make(sc))
		for id in s.pages:
			s.show_page(id)
			t.check(s.pages[id].visible, "%s/%s visible" % [sc, id])
			t.check(is_same(s.pages[id].snap, s._snap), "%s/%s shows the current snapshot" % [sc, id])
	s.use_fake(Fake.unchartered())
	t.check(s.charter_box.visible and not s.tabs.visible, "unchartered: charter message, no tabs")
	_free(s)

## The live path: a chartered facade (main's L1 stubs + whatever lanes merged) after a day of hours; its snapshot
## carries only the section 8 minimum keys, so every page must build without the fake's extension keys.
func scene_test_econ_ui_pages_build_from_live_econ(t) -> void:
	var host = Host.new(7, 2000)
	var e = Econ.new()
	t.check(e.charter(host.colony.econ_charter_input(), 0) == "", "charter")
	for i in 6:
		e.firms.create(DE.SECTORS[i].kind, i, DE.ACC_HH + DE.Cls.OWN)
	for i in 24:
		e.hour(host)
	var live := LiveSim.new()
	live.colony.econ = e
	var s = EconScreen.new()
	t.root.add_child(s)
	s.open(live)
	t.check(s.source.chartered() and is_same(s._snap, e.snapshot()), "live snapshot shown")
	for id in s.pages:
		s.show_page(id)
		if s.source.layer_running(id):
			t.check(is_same(s.pages[id].snap, s._snap) and s.pages[id].visible and not s.idle_box.visible, "live/%s built" % id)
		else:
			t.check(not s.pages[id].visible and s.idle_box.visible and s.idle_text.text != "", "live/%s: clean 'not running yet'" % id)
	s.submit(CE.set_rate(0, 500))
	t.check(s.sent.size() == 1, "live submit goes straight through (overrule, no confirm box)")
	_free(s)

## Lane late-clarity (QA F6): the real econ now feeds the Overview's day history (charts, change arrows, trend
## advice); it survives a save; the header shows one day counter (the charter calendar; its tooltip names the world day); the bottom line says
## what "citizens" are.
func scene_test_econ_ui_live_day_history_and_labels(t) -> void:
	var host = Host.new(7, 2000)
	var e = Econ.new()
	t.check(e.charter(host.colony.econ_charter_input(), 0) == "", "charter")
	var h0: Dictionary = e.snapshot().stats.hist
	t.check(h0.has("treasury") and (h0.treasury as Array).is_empty(), "no day closed yet: empty history")
	for i in 3 * DE.HOURS_PER_DAY:
		e.hour(host)
	var snap: Dictionary = e.snapshot()
	var hist: Dictionary = snap.stats.hist
	for k in ["treasury", "gdp_y", "u_bp", "infl_bp", "rate_bp", "wage_index", "pop", "gov_debt"]:
		t.check(hist.has(k) and (hist[k] as Array).size() == 3, "hist.%s has 3 day closes" % k)
	t.check(int(hist.pop[2]) > 0 and int(hist.treasury[2]) > 0 and int(hist.rate_bp[2]) > 0,
		"day close records the live indicators too (pop %d, treasury %d, rate %d)" % [int(hist.pop[2]),
		int(hist.treasury[2]), int(hist.rate_bp[2])])
	var e2 = Econ.new()
	e2.from_dict(e.to_dict())
	t.check(e2.snapshot().stats.hist == hist and e2.state_hash() == e.state_hash(), "day history survives save/load")
	# The record is taken at the day close (stats slot 12 of the last hour), so later slots may move the live
	# indicators: check order instead. Hours inside a day add nothing; the next close appends as the newest.
	for i in DE.HOURS_PER_DAY - 1:
		e2.hour(host)
	t.check(e2.snapshot().stats.hist == hist, "no new history entry before the day closes")
	e2.hour(host)
	var h4: Dictionary = e2.snapshot().stats.hist
	var kept := true
	for k in hist:
		kept = kept and (h4[k] as Array).size() == 4 and (h4[k] as Array).slice(0, 3) == hist[k]
	t.check(kept, "the next day close appends as the newest; older days keep their order")
	var old := e.to_dict()
	(old.stats as Dictionary).erase("day_r")
	(old.stats as Dictionary).erase("day_n")
	var e3 = Econ.new()
	e3.from_dict(old)
	t.check((e3.snapshot().stats.hist.treasury as Array).is_empty(), "old save without day history loads (empty)")
	var live := LiveSim.new()
	live.colony.econ = e
	var s = EconScreen.new()
	t.root.add_child(s)
	s.open(live)
	t.check(s.date_label.text.begins_with("Day 14") and not s.date_label.text.contains("Charter year"),
		"header: one day counter, the world's Day N like the top bar (simp-a) (%s)" % s.date_label.text)
	t.check(s.date_label.tooltip_text.begins_with("Charter year 1, day 4") and s.date_label.tooltip_text.contains("Day 14"),
		"calendar tooltip: the charter year (%s)" % s.date_label.tooltip_text)
	var ov = s.pages.overview
	t.check(ov.people == EUI.people_count(live), "People plaque reads the top bar's count: %d vs %d" % [ov.people,
		EUI.people_count(live)])
	t.check(not s.tab_shown("exchange") and s.current == "overview", "a new economy: no Exchange tab yet, opens on Overview")
	t.check(s.status_label.text == EUI.citizens_note() and s.status_label.text.contains("counts your people"), "citizens line")
	s.set_status("Rate set.")
	t.check(s.status_label.text == "Rate set.", "status message replaces the citizens line")
	s.set_status("")
	t.check(s.status_label.text == EUI.citizens_note(), "citizens line comes back")
	_free(s)

## Lane late-clarity (QA F7): the Advisor warns when inflation keeps rising or the treasury keeps falling, with one
## concrete step that matches who holds the lever.
func test_econ_ui_advisor_trend_warnings(t) -> void:
	var Over = load("res://ui/econ/page_overview.gd")
	var page = Over.new()
	var gov_role := -1
	var fin_role := -1
	for r in DE.ROLE_COUNT:
		if "econ_set_rate" in DE.ROLES[r].cmds:
			gov_role = r
		if "econ_set_tax" in DE.ROLES[r].cmds:
			fin_role = r
	var mk := func(infl: Array, cash: Array, auto: bool, roles: Array) -> Dictionary:
		var rows: Array = []
		for r in roles:
			rows.append({"role": r, "filled": true, "name": "Ada"})
		return {"ind": {"infl_bp": infl[-1], "rate_bp": 900, "treasury": cash[-1], "u_bp": 400, "gdp_growth_bp": 100},
			"bank": {"rate_bp": 900, "auto": auto}, "gov": {}, "officials": {"roles": rows},
			"stats": {"days": 10, "hist": {"infl_bp": infl, "treasury": cash}}}
	var flat_i := [300, 300, 300, 300]
	var flat_c := [500000, 500000, 500000, 500000]
	page.snap = mk.call(flat_i, flat_c, false, [])
	var steady: Array = page.advisor_hints(page.snap)
	t.check(steady.size() == 1 and String(steady[0]).begins_with("No warnings"), "steady: no warnings (%s)" % [steady])
	page.snap = mk.call([200, 400, 400, 700], flat_c, false, [])
	var a: Array = page.advisor_hints(page.snap)
	t.check(String(a[0]).begins_with("Inflation up from 2% to 7% in 3 days") and String(a[0]).contains("raise the bank rate a step"),
		"rising inflation, manual rate: raise it (%s)" % [a])
	page.snap = mk.call([200, 400, 400, 700], flat_c, true, [])
	a = page.advisor_hints(page.snap)
	t.check(String(a[0]).contains("turn rate Auto off"), "rising inflation, auto rate: turn Auto off (%s)" % [a])
	page.snap = mk.call([200, 400, 400, 700], flat_c, false, [gov_role])
	a = page.advisor_hints(page.snap)
	t.check(String(a[0]).contains("take the rate back"), "rising inflation, governor: take it back (%s)" % [a])
	page.snap = mk.call([200, 400, 300, 700], flat_c, false, [])
	a = page.advisor_hints(page.snap)
	t.check(not String(a[0]).begins_with("Inflation up"), "a dip breaks the run: no trend warning (%s)" % [a])
	page.snap = mk.call(flat_i, [1000000, 900000, 900000, 700000], false, [])
	a = page.advisor_hints(page.snap)
	t.check(String(a[0]).begins_with("Treasury down 30% in 3 days") and String(a[0]).contains("raise a tax or cut public wages"),
		"falling treasury: raise a tax (%s)" % [a])
	page.snap = mk.call(flat_i, [1000000, 900000, 900000, 700000], false, [fin_role])
	a = page.advisor_hints(page.snap)
	t.check(String(a[0]).contains("take back taxes"), "falling treasury, finance minister: take taxes back (%s)" % [a])
	page.snap = mk.call([200, 400, 400, 700], [1000000, 900000, 900000, 700000], false, [])
	a = page.advisor_hints(page.snap)
	t.check(a.size() == 2 and " ".join(a).contains("Treasury down") and " ".join(a).contains("Inflation up"), "both trends shown (%s)" % [a])
	# lane simp-a: the hidden-Freight line is a third line under two warnings, never pushed out
	page.snap.chartered = true
	page.snap.freight = {"shown": true, "companies": [], "lines": [], "open_bookings": 0}
	a = page.advisor_hints(page.snap)
	t.check(a.size() == 3 and String(a[2]) == EUI.FREIGHT_LATER and " ".join(a).contains("Treasury down"),
		"two warnings and the Freight line (%s)" % [a])
	page.snap = mk.call([300], [500000], false, [])
	page.snap.stats = {"days": 0, "hist": {}}
	a = page.advisor_hints(page.snap)
	t.check(a.size() == 1 and String(a[0]).begins_with("Charts fill in"), "first day: says when charts fill (%s)" % [a])
	# play-fix: "Output is shrinking" waits for the first full economy year, as the GDP tile's "Not yet" does
	page.snap = mk.call(flat_i, flat_c, false, [])
	page.snap.ind.gdp_growth_bp = -800
	page.snap.stats.days = DE.YEAR_DAYS - 1
	a = page.advisor_hints(page.snap)
	t.check(not " ".join(a).contains("shrinking"), "before a full year: no shrinking line (%s)" % [a])
	page.snap.stats.days = DE.YEAR_DAYS
	a = page.advisor_hints(page.snap)
	t.check(String(a[0]).begins_with("Output is shrinking 8% a year"), "after a full year it says so (%s)" % [a])
	page.free()

func scene_test_econ_ui_fits_720_and_1080(t) -> void:
	var s = _screen(t, "big")
	s.open(null)
	var old := GameTheme.ui_scale
	for sc in ["early", "boom", "crash", "big", "nobids"]:
		s.use_fake(_no_bids_fake() if sc == "nobids" else Fake.make(sc))
		for vp: Vector2 in [Vector2(1280, 720), Vector2(1920, 1080)]:
			var k := GameTheme.scale_for(vp)
			GameTheme.ui_scale = k
			s.root.theme = GameTheme.get_theme(k)
			GameTheme.rescale_tree(s.root)
			for id in s.pages:
				s.show_page(id)
				s.pages[id].refresh(s._snap)
				var got: Vector2 = s.panel.get_combined_minimum_size()
				t.check(got.x <= vp.x and got.y <= vp.y, "%s %s/%s: panel %s bigger than the screen" % [vp, sc, id, got])
				var pg: Vector2 = s.pages[id].get_combined_minimum_size()
				var room: Vector2 = EconPage.PAGE_SIZE * k
				t.check(pg.x <= room.x + 0.5 and pg.y <= room.y + 0.5, "%s %s/%s: page needs %s, has %s" % [vp, sc, id, pg, room])
				if id == "contracts":
					_check_contracts_summary(t, s.pages[id], "%s %s" % [vp, sc])
					if sc == "nobids":
						_check_no_bids_notes(t, s.pages[id], "%s %s" % [vp, sc])
	GameTheme.ui_scale = old
	s.root.theme = GameTheme.get_theme(old)
	GameTheme.rescale_tree(s.root)
	_free(s)

## v0.2.4 fit: the committed summary under the form is never trimmed ("...") and asks for at most two lines of height
## before any layout pass (an autowrap label with no settled width asked for one line per character and pushed the
## page off a 720p screen).
func _check_contracts_summary(t, pg, tag: String) -> void:
	var sm: Label = pg.summary
	var f: Font = sm.get_theme_font(&"font")
	var fs: int = sm.get_theme_font_size(&"font_size")
	var line_h: float = f.get_height(fs) + sm.get_theme_constant(&"line_spacing")
	var sb: StyleBox = sm.get_theme_stylebox(&"normal")
	var pad: float = sb.get_minimum_size().y if sb != null else 0.0
	var mh: float = sm.get_combined_minimum_size().y
	print("ECONFIT %s summary '%s' min %s line_h %.1f list min %s" % [tag, sm.text, sm.get_combined_minimum_size(), line_h,
		pg.list.get_combined_minimum_size()])
	t.check(mh <= 2.0 * line_h + pad + 0.5, "%s contracts: summary asks %.1f px tall, two lines are %.1f" % [tag, mh, 2.0 * line_h + pad])
	t.check(not sm.clip_text and sm.text_overrun_behavior == TextServer.OVERRUN_NO_TRIMMING,
		"%s contracts: the summary may trim" % tag)
	t.check(sm.text.replace("\n", " ").begins_with("Committed "), "%s contracts: summary reads '%s'" % [tag, sm.text])

## v0.2.4 fit: the "big" fake with every open contract unbid (one "no company can take this on", one "no bids yet"),
## so the fit test also covers the wrapped, indented no-bids notes on the board.
func _no_bids_fake() -> Dictionary:
	var snap: Dictionary = Fake.make("big")
	var first := true
	for it in snap.contracts.items:
		if String(it.state) == "open":
			it.bids = []
			it.nb = first
			first = false
	return snap

func _check_no_bids_notes(t, pg, tag: String) -> void:
	var notes := 0
	for l in pg.list.find_children("*", "Label", true, false):
		if (l as Label).text.begins_with("No "):
			notes += 1
			t.check((l as Label).text_overrun_behavior == TextServer.OVERRUN_NO_TRIMMING and not (l as Label).clip_text,
				"%s contracts: a no-bids note may trim" % tag)
	print("ECONFIT %s no-bids notes %d list min %s" % [tag, notes, pg.list.get_combined_minimum_size()])
	t.check(notes >= 1, "%s contracts: no no-bids note on the board" % tag)

## Lane edge-032: the window stands above the menu bar in every desktop size, with every page and every sort of world in
## it; what a page lacks in height its lists and charts give up, and a page that is still too tall scrolls.
func scene_test_econ_ui_stands_above_the_menu_bar(t) -> void:
	var old := GameTheme.ui_scale
	var Bar = load("res://ui/menu_bar.gd")
	var n3 = load("res://tests/test_nits_3.gd").new()
	for vp: Vector2 in [Vector2(1280, 720), Vector2(1366, 768), Vector2(1920, 1080), Vector2(2560, 1440)]:
		var pair := _phone_screen(t, vp, "big")
		var s = pair[1]
		for scaler in s.find_children("ThemeScaler", "", true, false):
			scaler._check()          # the game does this in the window's first frame: it puts the panel's top in place
		s.open(null)
		for sc in ["early", "boom", "crash", "big", "nobids"]:
			s.use_fake(_no_bids_fake() if sc == "nobids" else Fake.make(sc))
			for id in s.pages:
				s.show_page(id)
				_settle(s)
				n3._lay(s.root)      # and the parts outside a container take their new size, as in a frame
				var pg = s.pages[id]
				var tag := "%s %s/%s" % [vp, sc, id]
				var end: float = s.panel.get_global_rect().end.y
				var room: float = vp.y - Bar.reserve_px(vp)
				if pg.over() > 0 or sc == "big":
					print("ECONLOW %s: %d art px lower, %d over" % [tag, pg.short, pg.over()])
				t.check(end <= room + 0.5, "%s: the window ends at %.0f, the bar begins at %.0f (window %s in %s, as tall as %s)" % [tag, end, room,
					s.panel.get_global_rect(), s.center.get_global_rect(), n3._why(s.panel, 1)])
				t.check((pg.short == 0) == (vp.x == 1366.0), "%s: %d art px short" % [tag, pg.short])
				t.check(pg.over() == 0 or s.stack_scroll.get_v_scroll_bar().visible, "%s: %d art px too tall and no way to scroll" % [tag, pg.over()])
				for ch in pg.find_children("*", "Control", true, false):    # a chart that gave up height keeps its two numbers apart
					if is_instance_of(ch, EconChart) and ch.is_visible_in_tree() and ch._hi.visible:
						var two: float = ch._hi.get_combined_minimum_size().y + ch._lo.get_combined_minimum_size().y + 4.0 * GameTheme.ui_scale
						t.check(ch.art_size.y * GameTheme.ui_scale >= two, "%s: %s is %d art px high, its two numbers need %.0f px" % [tag, ch.name, ch.art_size.y, two])
		GameTheme.ui_scale = old
		pair[0].free()

## Lane edge-032: Apply does not move the tax warning's yearly balance. The part not sent and the part sent were rounded
## each on its own before Apply and as one sum after it, so the two could differ by the smallest coin.
func scene_test_econ_ui_apply_keeps_the_yearly_balance(t) -> void:
	var s = _screen(t, "early")
	var snap: Dictionary = Fake.make("early")
	snap.gov.budget["rate_days"] = 12
	s.use_fake(snap)
	s.open(null)
	s.show_page("levers")
	var pg = s.pages.levers
	var ap: Button = pg.find_child("TaxApply", true, false)
	var off := ""
	for steps in [-1, -2, -3, -4]:
		for i in 10:
			pg.sent = [[int(pg.snap.day), 10.0 + i * 0.1 / DE.YEAR_DAYS]]
			var rest: int = pg.tax_gap_y()
			pg.lv.inc1.st.nudge(steps)
			var before: int = pg.tax_gap_y()
			t.check(before != rest and not ap.disabled, "%d steps down moves the balance (%d, %d)" % [steps, rest, before])
			ap.pressed.emit()
			t.check(pg.sent.size() == 2 and not pg.pending_gap(), "sent (%s)" % [pg.sent])
			if pg.tax_gap_y() != before:
				off += " %d/%d: %d -> %d" % [steps, i, before, pg.tax_gap_y()]
			pg.lv.inc1.st.nudge(-steps)
	t.check(off == "", "Apply moved the yearly balance:" + off)
	_free(s)

## Lane simp-a: with Freight hidden the Advisor can show a third line; the charts give up that line so the Overview
## still fits its page at 720p and 1080p (before, the footer line was pushed under the Latest card).
func scene_test_econ_ui_overview_three_advisor_lines_fit(t) -> void:
	var s = _screen(t, "crash")
	s.open(null)
	var old := GameTheme.ui_scale
	var snap: Dictionary = Fake.make("crash")
	snap["chartered"] = true
	snap["freight"] = {"shown": true, "companies": [], "lines": [], "open_bookings": 0}
	s.use_fake(snap)
	var pg = s.pages["overview"]
	for vp: Vector2 in [Vector2(1280, 720), Vector2(1920, 1080)]:
		var k := GameTheme.scale_for(vp)
		GameTheme.ui_scale = k
		s.root.theme = GameTheme.get_theme(k)
		GameTheme.rescale_tree(s.root)
		s.show_page("overview")
		pg.refresh(snap)
		var hints: Array = pg.advisor_hints(snap)
		t.check(hints.size() == 3 and String(hints[2]) == EUI.FREIGHT_LATER and (pg.advice[2] as Label).visible,
			"%s: crash + hidden Freight shows three Advisor lines (%s)" % [vp, hints])
		t.check((pg.charts["gdp"].art_size as Vector2i).y == pg.CHART_H_3, "%s: charts give up the third line" % vp)
		var need: Vector2 = pg.get_combined_minimum_size()
		var room: Vector2 = EconPage.PAGE_SIZE * k
		t.check(need.y <= room.y + 0.5, "%s: overview with three Advisor lines needs %s, has %s" % [vp, need, room])
	snap["freight"] = {"shown": true, "companies": [], "lines": [{"id": 0}], "open_bookings": 0}
	pg.refresh(snap)
	t.check((pg.charts["gdp"].art_size as Vector2i).y == pg.CHART_H and not (pg.advice[2] as Label).visible,
		"Freight open: two lines, full-height charts")
	GameTheme.ui_scale = old
	s.root.theme = GameTheme.get_theme(old)
	GameTheme.rescale_tree(s.root)
	_free(s)

## Lane simp-b (simplicity review item 4): with fewer than EARLY_DAYS days of history the Overview shows the plain
## three-line summary (money, work, prices) instead of the nearly empty charts; from EARLY_DAYS days on, the charts.
func scene_test_econ_ui_overview_early_summary(t) -> void:
	var s = _screen(t, "crash")
	s.open(null)
	var snap: Dictionary = Fake.make("crash")
	var full: Dictionary = (snap.stats as Dictionary).hist
	var short := {}
	for k in full:
		short[k] = (full[k] as Array).slice(-2)
	var early: Dictionary = snap.duplicate()
	early["stats"] = (snap.stats as Dictionary).duplicate()
	early.stats["hist"] = short
	s.use_fake(early)
	var pg = s.pages["overview"]
	s.show_page("overview")
	pg.refresh(early)
	t.check(pg.early_box.visible and not pg.chart_row.visible, "2 days of history: the short summary, no charts")
	var want: Array = pg.early_text(early, 2)
	for i in 3:
		t.check((pg.early_lines[i] as Label).text == String(want[i]), "summary line %d: %s" % [i, want[i]])
	var tre := int((early.ind as Dictionary).get("treasury", 0))
	t.check(String(want[0]).contains(pg.money(tre)), "the money line names the treasury (%s)" % pg.money(tre))
	t.check(String(want[1]).contains("citizens at work") and not String(want[1]).contains("people"),
		"the work line counts citizens, not a second People number (%s)" % want[1])
	t.check(String(want[2]).contains("(2 so far)"), "the prices line says when the charts start (%s)" % want[2])
	var need: Vector2 = pg.get_combined_minimum_size()
	var room: Vector2 = EconPage.PAGE_SIZE * GameTheme.ui_scale
	t.check(need.y <= room.y + 0.5 and need.x <= room.x + 0.5, "early overview fits its page (%s in %s)" % [need, room])
	s.use_fake(snap)
	pg.refresh(snap)
	var days: int = pg.hist_days(full)
	t.check(days >= pg.EARLY_DAYS and pg.chart_row.visible and not pg.early_box.visible,
		"%d days of history: the charts are back" % days)
	_free(s)

func test_econ_ui_chart_redraws_only_on_new_data(t) -> void:
	var ch = EconChart.new()
	ch.art_size = Vector2i(120, 40)
	var a := [10, 20, 15, 30]
	ch.set_data([a], [EconChart.LINE_BRASS], {"fill": true})
	ch.set_data([a.duplicate()], [EconChart.LINE_BRASS], {"fill": true})
	t.check(ch.redraws == 1, "same data -> no redraw (%d)" % ch.redraws)
	ch.set_data([[10, 20, 15, 31]], [EconChart.LINE_BRASS], {"fill": true})
	t.check(ch.redraws == 2, "new data -> one redraw (%d)" % ch.redraws)
	t.check(ch._tex != null and ch._tex.get_size() == Vector2(120, 40), "texture at art size")
	ch.free()

# --- Work only when open and changed -----------------------------------------------------------------------------

func test_econ_ui_closed_screen_does_no_work(t) -> void:
	var s = _screen(null, "boom")
	s._process(1.0)
	s.use_fake(Fake.make("crash"))
	s._process(1.0)
	var total := 0
	for id in s.pages:
		total += int(s.pages[id].updates)
	t.check(s.polls == 0 and total == 0, "closed: polls %d, page updates %d" % [s.polls, total])
	t.check(not s.is_processing(), "closed: no _process")
	s.open(null)
	t.check(s.is_processing(), "open: processing")
	s.close()
	var after: int = s.pages[s.current].updates
	s.use_fake(Fake.make("boom"))
	s._process(1.0)
	t.check(s.pages[s.current].updates == after and not s.is_processing(), "closed again: no updates")
	s.free()

func test_econ_ui_open_screen_rewrites_only_on_new_snapshot(t) -> void:
	var s = _screen(null, "boom")
	s.open(null)
	var pg = s.pages[s.current]
	var n: int = pg.updates
	for i in 5:
		s._poll()
	t.check(pg.updates == n, "same snapshot: no rewrite (%d -> %d)" % [n, pg.updates])
	s.use_fake(Fake.make("boom"))       # new instance, same content: one rewrite
	t.check(pg.updates == n + 1, "new snapshot: one rewrite (%d)" % pg.updates)
	t.check(s.polls >= 5, "polled while open")
	s.free()

# --- Commands -------------------------------------------------------------------------------------------------

## v021-edminister (Owen 12-11): an official's lever is overruled, never a confirm box; the official stays on.
func test_econ_ui_overrule_flow(t) -> void:
	var s = _screen(null, "crash")                # finance minister holds taxes
	s.open(null)
	var cmd := CE.set_tax(0, "income", 0, 900)
	s.submit(cmd)
	t.check(s.sent.size() == 1 and s.sent[0] == cmd, "locked lever: the command goes straight through: %s" % [s.sent])
	t.check(not ("confirm" in s), "no take-back box any more")
	var off := ""
	for row in s._snap.officials.roles:
		if row.id == "finance":
			off = row.official.name
	t.check(off != "" and s.toast.visible and s.toast_label.text.begins_with("You overruled " + off + " (finance minister).")
		and s.toast_label.text.ends_with("stays on."), "toast names the official: " + s.toast_label.text)
	for c in s.sent:
		t.check(String(c.type) != "econ_fire_official", "nobody fired")
	s.sent.clear()
	s.hand_back("finance", "tax:income:0")
	t.check(s.sent.size() == 1 and s.sent[0].type == "econ_hand_back" and CE.validate(s.sent[0]) == "", "hand back sent: %s" % [s.sent])
	s.sent.clear()
	s.fire("finance")
	t.check(s.sent.size() == 1 and s.sent[0].type == "econ_fire_official", "fire only on purpose")
	s.sent.clear()
	s.toast.visible = false
	s.submit(CE.set_subsidy(0, "bread", 500))     # the player's lever: straight through, no toast
	t.check(s.sent.size() == 1 and s.sent[0].type == "econ_set_subsidy" and not s.toast.visible, "free lever sent at once")
	s.free()

## Every page lists its controls in test_actions(); each must emit exactly the expected, valid commands.
func scene_test_econ_ui_every_control_emits_its_command(t) -> void:
	var s = _screen(t, "boom")
	s.open(null)
	var n := 0
	for id in s.pages:
		var pg = s.pages[id]
		if not pg.has_method("test_actions"):
			t.check(false, "%s has no test_actions()" % id)
			continue
		var acts: Array = pg.test_actions()
		t.check(acts.size() > 0 or id == "news" or id == "overview", "%s lists its actions" % id)
		for a in acts:
			s.use_fake(Fake.make(String(a.get("scenario", "boom"))))
			s.show_page(id)
			s.sent.clear()
			(a.do as Callable).call()
			var want: Array = a.expect
			t.check(s.sent.size() == want.size(), "%s/%s: sent %d commands, want %d: %s" % [id, a.name, s.sent.size(), want.size(), s.sent])
			for i in mini(want.size(), s.sent.size()):
				var got: Dictionary = s.sent[i]
				t.check(CE.validate(got) == "", "%s/%s: invalid command %s (%s)" % [id, a.name, got, CE.validate(got)])
				for as_sent in [got, JSON.parse_string(JSON.stringify(got))]:     # orders-hard: also as the wire brings it
					t.check(CmdCheck.refusal(as_sent) == "", "%s/%s: %s in %s" % [id, a.name, CmdCheck.refusal(as_sent), as_sent])
				for k in want[i]:
					t.check(got.has(k) and str(got[k]) == str(want[i][k]), "%s/%s: %s = %s, want %s" % [id, a.name, k, got.get(k), want[i][k]])
			n += 1
	t.check(n >= 12, "at least 12 control actions covered (%d)" % n)
	_free(s)

func test_econ_ui_toast_on_big_news_only(t) -> void:
	var s = _screen(null, "boom")
	var snap: Dictionary = Fake.make("boom")
	t.check(s.scan_news(snap) == "", "first scan only records the newest seq")
	var later := snap.duplicate(true)
	later.news.items.push_front({"seq": 999, "h": 99, "kind": DE.NewsKind.PRICE_MOVE, "subject": 3, "cause": 1, "mag_bp": 900, "a": 0, "b": 0, "text": "Planks up 9%"})
	t.check(s.scan_news(later) == "", "small news: no toast")
	var crash := later.duplicate(true)
	crash.news.items.push_front({"seq": 1000, "h": 100, "kind": DE.NewsKind.FIN_CRISIS, "subject": 0, "cause": 11, "mag_bp": -3000, "a": 0, "b": 0, "text": "Market crash"})
	t.check(s.scan_news(crash) == "Market crash" and s.toast.visible, "crash toasts")
	t.check(s.scan_news(crash) == "", "same news never toasts twice")
	s.free()

## v0.2.1: with the window open the panel fills the screen, and the toast at the panel's bottom half-covered the
## footer buttons. Now it sits on the title row (labels only): its bottom stays above the tab row, far from the
## footer, and it never overlaps a button or the status line (tools/econ_tabs_shot.gd --toast=1 checks the real
## rects at 1920x1080 and 1280x720 on cloud).
## A scene test: a pure test has no tree, so the holder had no size (the v021-crew gate 1 caught that); each size is
## set on the holder like the window would.
func scene_test_econ_ui_toast_open_sits_on_title_row(t) -> void:
	var s = _screen(t, "boom")
	s.open(null)
	s.show_toast("Ironworks Company went bankrupt: 40 workers out of a job, its loans written off")
	var holder := s.toast.get_parent() as Control
	var old := GameTheme.ui_scale
	for view: Vector2 in [Vector2(1280, 720), Vector2(1920, 1080)]:
		var k := GameTheme.scale_for(view)
		GameTheme.ui_scale = k
		s.root.theme = GameTheme.get_theme(k)
		GameTheme.rescale_tree(s.root)
		holder.size = view
		s._place_toast()
		var hr: Rect2 = s.open_header_rect(view)
		var sep := float((s._header.get_parent() as Control).get_theme_constant(&"separation"))
		var r := Rect2(s.toast.position, s.toast.size)
		t.check(r.size.y > 0.0, "%s: toast laid out (%s)" % [view, r])
		# v024-simp (item 14): a toast that fits the gap between the date and the hint sits on the title row; a wider
		# one (this one) goes under the tab row, never over the date and currency name.
		var on_row := r.end.y <= hr.end.y + sep
		var under := r.position.y >= hr.end.y + sep
		t.check(on_row or under, "%s: toast %s on the title row (bottom <= %.0f) or under the tabs (top >= %.0f)" % [view, r, hr.end.y + sep, hr.end.y + sep])
		if on_row:
			var left: float = hr.position.x + s.title.get_combined_minimum_size().x + s.date_label.get_combined_minimum_size().x
			t.check(r.position.x >= left, "%s: toast on the title row starts right of the date (%.0f >= %.0f)" % [view, r.position.x, left])
		t.check(r.end.y < view.y * 0.25, "%s: toast %s is near the top, far from the footer" % [view, r])
		t.check(r.position.x >= 0.0 and r.end.x <= view.x + 0.5 and r.position.y >= 0.0, "%s: toast %s on screen" % [view, r])
		s.close()
		t.check(Rect2(s.toast.position, s.toast.size).end.y > view.y * 0.5, "%s: closed: back above the bottom bars" % view)
		s.open(null)
	GameTheme.ui_scale = old
	s.root.theme = GameTheme.get_theme(old)
	GameTheme.rescale_tree(s.root)
	_free(s)

# --- Layers not in the build yet + menu slot 6 -----------------------------------------------------------------

## A page whose economy layer is missing (the L1 stub: no probe method) shows "Not running yet" and is never
## refreshed; with the layer present it shows its data. Live facade: whatever this branch has (main today: stubs).
func scene_test_econ_ui_missing_layers_show_not_running(t) -> void:
	var host = Host.new(7, 2000)
	var e = Econ.new()
	t.check(e.charter(host.colony.econ_charter_input(), 0) == "", "charter")
	e.hour(host)
	var live := LiveSim.new()
	live.colony.econ = e
	var s = EconScreen.new()
	t.root.add_child(s)
	s.open(live)
	for id in s.source.LAYERS:
		var l: Array = s.source.LAYERS[id]
		var want: bool = e.get(String(l[0])).has_method(String(l[1]))
		t.check(s.source.layer_running(id) == want, "live %s: running %s, want %s" % [id, s.source.layer_running(id), want])
		var before: int = s.pages[id].updates
		s.show_page(id)
		t.check(s.idle_box.visible == (not want) and s.pages[id].visible == want, "live %s: idle box / page visibility" % id)
		if not want:
			t.check(s.pages[id].updates == before, "live %s: idle page was refreshed" % id)
	for id in ["overview", "levers", "news"]:
		t.check(s.source.layer_running(id), "%s needs only the core" % id)
	_free(s)
	# Fake: every layer runs, unless the snapshot lists the page in "_missing".
	var f = _screen(t, "early")
	f.open(null)
	for id in f.source.LAYERS:
		f.show_page(id)
		t.check(f.pages[id].visible and not f.idle_box.visible, "fake %s runs" % id)
	var snap: Dictionary = Fake.make("big").duplicate()
	snap["_missing"] = f.source.LAYERS.keys()
	f.use_fake(snap)
	for id in f.source.LAYERS:
		f.show_page(id)
		t.check(not f.pages[id].visible and f.idle_box.visible and f.idle_text.text.length() > 10, "fake %s missing: not running" % id)
	f.show_page("overview")
	t.check(f.pages["overview"].visible and not f.idle_box.visible, "overview unaffected")
	_free(f)

func _key(k: Key, down := true) -> InputEventKey:
	var e := InputEventKey.new()
	e.physical_keycode = k
	e.keycode = k
	e.pressed = down
	return e

func _tap(m, k: Key) -> void:
	m._input(_key(k))
	m._unhandled_input(_key(k))
	m._input(_key(k, false))

## Menu slot 6 = the economy window: locked before the charter (hint names the Town Hall), G and 6 show the hint
## and open nothing; once unlocked (charter, or a sandbox override through the registry) 6 / G open and close it.
func scene_test_econ_ui_menu_slot_6(t) -> void:
	var m = load("res://game/main.gd").new()
	m.show_title = false
	m.save_dir = t.tmp_dir + "econui_saves/"
	m.worlds_dir = t.tmp_dir + "econui_worlds/"
	t.root.add_child(m)
	m.quick_path = m.save_dir + "quick.json"
	var i: int = m.menus.slot_of("economy")
	t.check(i == 5, "economy is slot 6")
	t.check(not m.econ_chartered() and not m.menus.is_unlocked(i), "locked before the charter")
	t.check(m.menus.hint(i) == MenuRegistry.HINT_ECONOMY and "Town Hall" in m.menus.hint(i), "hint: %s" % m.menus.hint(i))
	_tap(m, KEY_6)
	t.check(not m.econ_screen.is_open() and m.menu_bar.hint_box.visible, "6 while locked: hint, nothing opens")
	_tap(m, KEY_G)
	t.check(not m.econ_screen.is_open(), "G while locked opens nothing")
	m.menus.entries[i]["unlocked"] = func(): return true    # what the charter (or a sandbox override) does
	_tap(m, KEY_6)
	t.check(m.econ_screen.is_open() and m.menus.open_slot() == i, "6 opens the economy window")
	_tap(m, KEY_6)
	t.check(not m.econ_screen.is_open(), "6 again closes it")
	_tap(m, KEY_G)
	t.check(m.econ_screen.is_open(), "G opens it")
	m.econ_screen._unhandled_key_input(_key(KEY_G))
	t.check(not m.econ_screen.is_open(), "G closes it")
	_tap(m, KEY_5)
	_tap(m, KEY_6)
	t.check(m.econ_screen.is_open() and not m.tech_screen.is_open(), "one menu at a time (tech closed)")
	_tap(m, KEY_ESCAPE)
	m.queue_free()

## Overview plaque sub notes are whole or absent, never clipped ("balanc", "after d..." at 1080p before): fit_sub picks
## the first wording that fits beside the 2x value at every value width the plaques can show.
func test_econ_ui_overview_sub_notes_fit(t) -> void:
	var Over = load("res://ui/econ/page_overview.gd")
	var PF = load("res://ui/theme/pixel_font.gd")
	t.check(Over.fit_sub("22.0k PST", ["balanced", "even"]) == "even", "treasury 22.0k: 'balanced' does not fit, 'even' does")
	t.check(Over.fit_sub("0.00 PST", ["after day 1", "pending"]) == "pending", "GDP before day 1: 'pending'")
	t.check(Over.fit_sub("160k PTR", ["deficit"]) == "deficit", "treasury 160k: 'deficit' fits")
	t.check(Over.fit_sub("4%", ["governor"]) == "governor", "a short value keeps the long wording")
	t.check(Over.fit_sub("15.67 PTR", ["a day"]) == "a day", "wage: 'a day' fits")
	# The widest values a money plaque can show (digits are all one width): whatever fit_sub picks fits by the plaque's
	# own sums, and the treasury always keeps a budget word.
	for v in ["9,999 PST", "99.99 MWM", "99.9k PST", "999k PST", "99.9M PST"]:
		var room: int = Over.PLAQUE_W - Over.PLAQUE_PAD - Over.SUB_SEP - 2 * (PF.text_width(v) + 1)
		for subs in [["deficit"], ["surplus", "saving"], ["balanced", "even"], ["125.5% of GDP", "125.5% GDP"]]:
			var got: String = Over.fit_sub(v, subs)
			t.check(got == "" or PF.text_width(got) + 1 <= room, "%s: '%s' fits its room %d" % [v, got, room])
	for v in ["9,999 PST", "99.9k PST"]:
		for subs in [["deficit"], ["surplus", "saving"], ["balanced", "even"]]:
			t.check(Over.fit_sub(v, subs) != "", "treasury %s keeps a budget word from %s" % [v, subs])
	t.check(Over.fit_sub("123,456", ["99.9k at work", "99.9k work"]) == "99.9k work", "citizens 123,456: the short 'work' form")

# --- Phone layout (v023-econphone) ------------------------------------------------------------------------------

## Every visible button under n.
func _phone_buttons(n: Node, acc: Array) -> Array:
	for ch in n.get_children():
		if ch is BaseButton and (ch as Control).visible:
			acc.append(ch)
		if ch is CanvasItem and not (ch as CanvasItem).visible:
			continue
		_phone_buttons(ch, acc)
	return acc

## The screen in its own window of size vp (the headless window is 64x64, below the 320 px phone floor).
func _phone_screen(t, vp: Vector2, scenario: String) -> Array:
	var sv := SubViewport.new()
	sv.size = Vector2i(vp)
	t.root.add_child(sv)
	var s = EconScreen.new()     # its _init themes the root with GameTheme.apply, which guesses the scale from the test root
	GameTheme.ui_scale = GameTheme.scale_for(vp)
	sv.add_child(s)
	s.root.theme = GameTheme.get_theme(GameTheme.ui_scale)
	GameTheme.rescale_tree(s.root)
	s.use_fake(Fake.make(scenario))
	return [sv, s]

## A layout pass now, as a frame would do it: containers sort top-down and wrapped labels re-measure at their new
## width (a sync test never gets the deferred sort, so an autowrap label would still be measured 1 px wide).
static func _sort(n: Node) -> void:
	if n is Container:
		n.notification(Container.NOTIFICATION_SORT_CHILDREN)
	for c in n.get_children():
		_sort(c)

static func _settle(s) -> void:
	for i in 6:
		_sort(s.root)
		for c in s.panel.find_children("*", "Control", true, false):
			(c as Control).update_minimum_size()

## Failure detail: names of the nodes under `n` that still carry a phone change (first 6).
static func _touched(n: Node, out: Array) -> String:
	if n.has_meta(&"econ_phone") and out.size() < 6:
		out.append("%s(%s)" % [n.name, n.get_class()])
	for c in n.get_children():
		_touched(c, out)
	return ", ".join(out)

## Failure detail: the chain of tallest shown children under `c` (name, class, minimum size).
func _tallest(c: Control) -> String:
	var out: Array = []
	var n := c
	for i in 10:
		var best: Control = null
		var kids: Array = []
		for ch in n.get_children():
			if ch is Control and (ch as Control).visible:
				var m := (ch as Control).get_combined_minimum_size()
				kids.append("%s:%d" % [ch.name, int(m.y)])
				if best == null or m.y > best.get_combined_minimum_size().y:
					best = ch
		out.append("%s(%s %s) [%s]" % [n.name, n.get_class(), n.get_combined_minimum_size(), ", ".join(kids.slice(0, 8))])
		if best == null:
			break
		n = best
	return " > ".join(out)

## At 393x852 and 320x568 (ui_scale 1) the window takes the phone layout: the panel fits inside the window less the
## margin, every shown tab's page fits the page scroll's width (no sideways scroll), the tab grid fits, and every
## shown button (tabs, Close, the page's own) is at least the phone tap floor (EconPhone.TAP_ART) tall and wide.
func scene_test_econ_ui_phone_fits_393_and_320(t) -> void:
	var EconPhone = load("res://ui/econ/econ_phone.gd")
	var old := GameTheme.ui_scale
	for vp: Vector2 in [Vector2(393, 852), Vector2(320, 568)]:
		for sc in ["early", "boom", "crash", "big"]:
			var pair := _phone_screen(t, vp, sc)
			var sv: SubViewport = pair[0]
			var s = pair[1]
			s.open(null)
			var k := GameTheme.ui_scale
			var tap := float(EconPhone.TAP_ART * k)
			t.check(k == 1 and s.phone, "%s %s: phone layout at scale %d (phone %s)" % [vp, sc, k, s.phone])
			t.check(s.close_btn.is_visible_in_tree() and s.tabs_grid.visible and not s.tabs.visible and s.page_scroll.visible,
				"%s %s: Close button, tab grid and page scroll shown" % [vp, sc])
			var shown := 0
			for id in s.pages:
				if not s.tab_shown(id):
					continue
				shown += 1
				s.show_page(id)
				_settle(s)
				var room := Vector2(vp.x - 2.0 * s.PHONE_MARGIN * k, vp.y - s.TOP_ART * k)
				var pm: Vector2 = s.panel.get_combined_minimum_size()
				t.check(pm.x <= room.x + 0.5 and pm.y <= room.y + 0.5, "%s %s/%s: panel %s fits %s%s" % [vp, sc, id, pm, room,
					"" if pm.y <= room.y + 0.5 else " | tallest: " + _tallest(s.panel)])
				var pw: float = s.phone_page_w()
				var pg: Vector2 = s.pages[id].get_combined_minimum_size()
				t.check(pg.x <= pw + 0.5, "%s %s/%s: page needs %.0f px across, has %.0f" % [vp, sc, id, pg.x, pw])
				var small: Array = []
				for b in _phone_buttons(s.panel, []):
					var m: Vector2 = (b as Control).get_combined_minimum_size()
					if m.y < tap - 0.5 or m.x < tap - 0.5:
						small.append("%s %s" % [b.name, m])
				t.check(small.is_empty(), "%s %s/%s: every button at least %d px: %s" % [vp, sc, id, int(tap), ", ".join(small.slice(0, 4))])
				# A wrapped button is never narrower than its longest word (no "Househo / ld").
				var broken: Array = []
				for b in _phone_buttons(s.panel, []):
					if not (b is Button) or (b as Button).autowrap_mode == TextServer.AUTOWRAP_OFF:
						continue
					var bb := b as Button
					var sb: StyleBox = bb.get_theme_stylebox(&"normal")
					var room_w := bb.size.x - (sb.get_minimum_size().x if sb != null else 0.0)
					var f: Font = bb.get_theme_font(&"font")
					var fs: int = bb.get_theme_font_size(&"font_size")
					for word in bb.text.split(" ", false):
						if f.get_string_size(word, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x > room_w + 0.5:
							broken.append("%s '%s' %.0f > %.0f" % [bb.name, word, f.get_string_size(word, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x, room_w])
				t.check(broken.is_empty(), "%s %s/%s: no button breaks a word: %s" % [vp, sc, id, ", ".join(broken.slice(0, 4))])
			var tg: Vector2 = s.tabs_grid.get_combined_minimum_size()
			t.check(tg.x <= s.phone_page_w() + 40.0, "%s %s: tab grid %.0f px across fits" % [vp, sc, tg.x])
			t.check(shown >= 5, "%s %s: %d tabs shown" % [vp, sc, shown])
			sv.free()
	GameTheme.ui_scale = old

## small-5: with the Auto button in the Reserve row the text beside it is whole and on one line at all three sizes, for a
## number that stands and for the largest change ("keeps ..." was cut at 1280x720, broken over two lines at 393x852).
func scene_test_econ_ui_reserve_text_whole_beside_auto(t) -> void:
	var old := GameTheme.ui_scale
	for vp: Vector2 in [Vector2(1280, 720), Vector2(393, 852), Vector2(320, 568)]:
		var pair := _phone_screen(t, vp, "early")
		var s = pair[1]
		s.open(null)
		s.show_page("levers")
		var pg = s.pages.levers
		(pg.pick_buttons[DE.good("planks")] as Button).pressed.emit()
		var d: Dictionary = pg.lv.reserve
		for v: int in [int(d.cur), pg.RES_HI, 0]:
			d.st.set_value(v)
			pg._mark(d)
			_settle(s)
			var l: Label = d.dl
			var need: float = l.get_theme_font(&"font").get_string_size(l.text, HORIZONTAL_ALIGNMENT_LEFT, -1, l.get_theme_font_size(&"font_size")).x
			t.check(pg.auto_res.visible and l.text != "" and need <= l.size.x + 0.5, "%s, reserve %d -> %d: Auto shown %s, '%s' needs %.0f px, has %.0f" % [
				vp, int(d.cur), v, pg.auto_res.visible, l.text, need, l.size.x])
		(pair[0] as SubViewport).free()
	GameTheme.ui_scale = old

## At 1280x720 the panel is PANEL_ART wide and as tall as the room above the menu bar (lane edge-032: 316 of its 340 art
## px; the whole panel lay over the bar), the tabs are one row, the pages sit in
## the fixed page box and nothing carries a phone change; a window that went phone-sized and back is the same again.
func scene_test_econ_ui_desktop_unchanged_at_1280(t) -> void:
	var EconPhone = load("res://ui/econ/econ_phone.gd")
	var old := GameTheme.ui_scale
	var pair := _phone_screen(t, Vector2(1280, 720), "big")
	var sv: SubViewport = pair[0]
	var s = pair[1]
	s.open(null)
	var k := GameTheme.ui_scale
	var before := {}
	for id in s.pages:
		s.show_page(id)
		_settle(s)
		before[id] = s.pages[id].get_combined_minimum_size()
	var desk := func(when: String) -> void:
		t.check(not s.phone and k == 2, "%s: desktop layout at 1280x720 (phone %s, scale %d)" % [when, s.phone, k])
		t.check(s.panel.custom_minimum_size == Vector2(s.PANEL_ART.x, 316) * k, "%s: panel min %s" % [when, s.panel.custom_minimum_size])
		t.check(s.tabs.visible and not s.tabs_grid.visible and s.tabs.get_child_count() == s.PAGES.size(), "%s: tabs in one row" % when)
		t.check(s.stack.visible and not s.page_scroll.visible and s.pages["overview"].get_parent() == s.stack, "%s: pages in the page box" % when)
		t.check(not s.close_btn.visible and not s._sub.visible and s.date_label.get_parent() == s._header and s._hint.get_parent() == s._header,
			"%s: header as before" % when)
		t.check(s._header.get_child(1) == s.date_label and s._header.get_child(3) == s._hint, "%s: header order title, date, gap, hint" % when)
		t.check(not EconPhone.touched(s.panel), "%s: nothing under the panel carries a phone change: %s" % [when, _touched(s.panel, [])])
	desk.call("first open")
	# To a phone-sized window and back.
	GameTheme.ui_scale = 1
	s.root.theme = GameTheme.get_theme(1)
	GameTheme.rescale_tree(s.root)
	sv.size = Vector2i(393, 852)
	s._relayout()
	for id in s.pages:
		s.show_page(id)
	t.check(s.phone and EconPhone.touched(s.panel), "393x852: phone layout, pages reflowed")
	GameTheme.ui_scale = 2
	s.root.theme = GameTheme.get_theme(2)
	GameTheme.rescale_tree(s.root)
	sv.size = Vector2i(1280, 720)
	s._relayout()
	desk.call("back from 393")
	for id in s.pages:
		s.show_page(id)
		_settle(s)
		var now: Vector2 = s.pages[id].get_combined_minimum_size()
		t.check(now == before[id], "back from 393 %s: page min %s, was %s" % [id, now, before[id]])
	sv.free()
	GameTheme.ui_scale = old

## v023-econphone Job 2: each active carrier's Buy out button shows its price (snapshot companies[].buyout, the sim's
## freight.buyout_price), short on the button and in full in the tooltip; a closed carrier has no button.
func scene_test_econ_ui_freight_buyout_shows_price(t) -> void:
	var old := GameTheme.ui_scale
	var pair := _phone_screen(t, Vector2(1280, 720), "boom")
	var sv: SubViewport = pair[0]
	var s = pair[1]
	s.open(null)
	s.show_page("freight")
	var pg = s.pages["freight"]
	var comps: Array = s.source.fake.get("freight", {}).get("companies", [])
	t.check(comps.size() > 0 and pg.co_rows.size() >= comps.size(), "boom: carriers listed (%d)" % comps.size())
	for i in comps.size():
		var c: Dictionary = comps[i]
		var b: Button = pg.co_rows[i].btn
		if not bool(c.get("active", false)):
			t.check(not b.visible, "%s: closed, no Buy out button" % c.name)
			continue
		var price := int(c.get("buyout", 0))
		var want: String = "Buy out " + pg._bare(pg.money_short(price))
		t.check(price > 0 and b.text == want, "%s: button '%s', want '%s'" % [c.name, b.text, want])
		t.check(b.tooltip_text.contains(pg.money(price)), "%s: tooltip names the full price %s" % [c.name, pg.money(price)])
	sv.free()
	GameTheme.ui_scale = old
