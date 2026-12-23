extends RefCounted
## Lane words-1222 (play test 2026-12-22, second half): the words a new friend trips over. Goals that fit, one line for
## a store at 0, an outpost refused with its reason, a family that saves up, and the Economy screen's plain words.

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const Goals = preload("res://sim/goals.gd")
const GameTheme = preload("res://ui/game_theme.gd")
const SH = preload("res://ui/survival_hud.gd")
const CH = preload("res://ui/colony_hud.gd")
const PF = preload("res://tests/test_playfix_1222.gd")
const TG = preload("res://tests/test_goals.gd")
const TO = preload("res://tests/test_outposts.gd")
const EUI = preload("res://ui/econ/econ_ui.gd")
const DE = preload("res://sim/econ/defs_econ.gd")

const SEED := 424242
const SIZES := [Vector2i(1280, 720), Vector2i(1920, 1080)]
const R := Defs.Res

static func _town(cit := false):
	var s = Sim.new()
	Sim.citizens_new_worlds = cit
	s.new_game(SEED)
	Sim.citizens_new_worlds = false
	if cit:
		s.step()     # the families arrive with the first tick
	return s

## Goods r of the town: its own share with citizens, and the stock itself.
static func _set_town(c, r: int, n: int) -> void:
	if c.cit_host != null:
		c.cit_host.cit.pub[r] = n
	c.stock[r] = n

static func _site(c, kind: String, dx: int, own := 0) -> Dictionary:
	var b: Dictionary = c._new_building(kind, c.home.x + dx, c.home.y + 4)
	b["own"] = own
	c._add_building(b)
	return b

# --- 8: goals that fit ---

func test_goals_only_offers_cards_that_fit(t) -> void:
	var c = TG._fake(3)
	c.stock[R.IRON] = 0
	var none: Array = []
	var iron: Array = []
	for cd in Goals.CARDS:
		if int(cd.tier) <= 3 and Goals.fits(c, cd, {}):
			none.append(String(cd.id))
	c.produced[R.IRON] = 1
	for cd in Goals.CARDS:
		if int(cd.tier) <= 3 and Goals.fits(c, cd, {}):
			iron.append(String(cd.id))
	t.check(not none.has("power"), "no iron yet: no wind turbine card (%s)" % [none])
	t.check(iron.has("power"), "the first iron brings it back (%s)" % [iron])
	t.check(none.size() >= 3, "three cards are still there without iron (%s)" % [none])
	for cd in Goals.CARDS:
		if String(cd.id) == "homes":
			var need := int(cd.steps[0][2])
			t.check(Goals.fits(c, cd, {"house": need - 1}), "homes: %d houses, still offered" % (need - 1))
			t.check(not Goals.fits(c, cd, {"house": need}), "homes: %d houses stand, not offered" % need)
			t.check(not Goals.fits(c, cd, {"house": need - 1, "stone_house": 1}), "homes: stone houses count")

func scene_test_one_step_left_is_one_line(t) -> void:
	var keep: int = GameTheme.ui_scale
	for vp: Vector2i in SIZES:
		var h := PF.new()
		var m = h._main_at(t, vp)
		var g = h._goals(m)
		var rows := [["Set a tax rate: Economy (Y), Taxes & levers", false], ["Hire a works crew", true], ["Open the market", true]]
		var tall := 0.0
		for left in [2, 1]:
			rows[1][1] = left == 1
			for n in g.col.get_children():
				g.col.remove_child(n)
				n.queue_free()
			g._build_first(rows)
			PF._sort(g.root)
			var pan: Control = g.col.find_child("FirstSteps", true, false)
			t.check(pan != null and pan.find_child("FirstHide", true, false) != null, "%s: %d left: a card with its x" % [vp, left])
			var high: float = pan.get_combined_minimum_size().y
			if left == 2:
				tall = high
			else:
				var l = pan.find_child("First0", true, false)
				t.check(l != null and String(l.text).replace("\n", " ") == "> Set a tax rate: Economy (Y)", "%s: the line '%s'" % [vp, l.text if l != null else "none"])
				t.check(high < tall * 0.6, "%s: one step left is small: %s beside %s" % [vp, high, tall])
		h._drop(m, keep)

# --- 9: a good at 0 ---

func test_store_line_says_what_waits_and_what_to_do(t) -> void:
	for cit in [false, true]:
		var s = _town(cit)
		var c = s.colony
		var tag := "citizens %s" % cit
		for r in [R.LOGS, R.STONE, R.PLANKS]:
			_set_town(c, r, 50)
		t.check(SH.short_good(c) == -1, "%s: all there, no line (%d)" % [tag, SH.short_good(c)])
		_set_town(c, R.STONE, 0)
		t.check(SH.short_good(c) == -1, "%s: stone 0 and nothing waits: no line" % tag)
		for i in 3:
			_site(c, "mill", 6 + i * 4)
		t.check(SH.sites_waiting(c, R.STONE) == 3 and SH.short_good(c) == R.STONE, "%s: 3 sites wait for stone (%d, %d)" % [
			tag, SH.sites_waiting(c, R.STONE), SH.short_good(c)])
		t.check(SH.short_text(c, R.STONE) == "No stone. 3 sites wait for it. Build a quarry on grey rock.", "%s: '%s'" % [tag, SH.short_text(c, R.STONE)])
		_site(c, "quarry", -8)
		t.check(SH.short_text(c, R.STONE).ends_with("Finish the quarry first."), "%s: '%s'" % [tag, SH.short_text(c, R.STONE)])
		for b in c.buildings:
			if b.kind == "quarry":
				b.done = true
				b.workers = 0
		t.check(SH.short_text(c, R.STONE).ends_with("Put workers in the quarry."), "%s: '%s'" % [tag, SH.short_text(c, R.STONE)])
		c.sandbox = true
		t.check(SH.short_good(c) == -1, "%s: a sandbox never says it" % tag)

func test_store_line_without_a_quarry(t) -> void:
	var s = _town()
	var c = s.colony
	c.stock[R.STONE] = 0
	_site(c, "mill", 6)
	t.check(SH.short_text(c, R.STONE) == "No stone. 1 site waits for it. Build a quarry on grey rock.", "'%s'" % SH.short_text(c, R.STONE))
	for r in Defs.RES_COUNT:
		c.stock[r] = 0
	if c.food_stored() <= 0:
		t.check(SH.short_good(c) == R.FOOD and SH.short_text(c, R.FOOD).begins_with("No food left."), "no food goes first")

func scene_test_store_line_shows_in_one_place(t) -> void:
	var keep: int = GameTheme.ui_scale
	for vp: Vector2i in SIZES:
		var h := PF.new()
		var m = h._main_at(t, vp)
		m.hud_survival.close_help()
		var c = m.sim.colony
		var hs = m.hud_survival
		hs._show_short(c, m.sim)
		t.check(not hs.banner.visible, "%s: a new world says nothing" % vp)
		c.stock[R.STONE] = 0
		_site(c, "mill", 6)
		hs._show_short(c, m.sim)
		t.check(not hs.banner.visible, "%s: not on the first tick" % vp)
		m.sim.tick += SH.SHORT_HOLD_TICKS
		hs._show_short(c, m.sim)
		for i in 3:
			PF._sort(hs.root)
		t.check(hs.banner.visible and hs.banner_label.text == SH.short_text(c, R.STONE), "%s: the line '%s'" % [vp, hs.banner_label.text])
		t.check(not hs.banner_button.visible, "%s: without the storage button" % vp)
		var b: Rect2 = hs.banner.get_global_rect()
		t.check(Rect2(Vector2.ZERO, Vector2(vp)).encloses(b), "%s: on screen %s" % [vp, b])
		c.stock[R.STONE] = 5
		hs._show_short(c, m.sim)
		t.check(not hs.banner.visible, "%s: gone when there is stone again" % vp)
		h._drop(m, keep)

func test_outpost_needs_a_bit_of_each_good(t) -> void:
	for cit in [false, true]:
		var s = _town(cit)
		var c = s.colony
		c.tech.done["logistics"] = true
		var y: int = TO._row(c)
		var x: int = c.home.x
		s.player(0).explore.reveal_disc(s.world, x, y, 8)
		var cost: Array = Defs.bdef("outpost").cost
		for r in cost.size():
			if int(cost[r]) > 0:
				_set_town(c, r, 3)
		var ok: String = c.placement_error("outpost", x, y)
		t.check(not ok.begins_with("no "), "citizens %s: a bit of each good is enough ('%s')" % [cit, ok])
		_set_town(c, R.STONE, 0)
		var no: String = c.placement_error("outpost", x, y)
		if ok == "":
			t.check(no == "no stone, an outpost needs %d" % int(cost[R.STONE]), "citizens %s: '%s'" % [cit, no])
		t.check(c.outpost_short() == "no stone, an outpost needs %d" % int(cost[R.STONE]), "citizens %s: outpost_short '%s'" % [cit, c.outpost_short()])
		c.sandbox = true
		t.check(c.outpost_short() == "", "a sandbox is never short")

# --- 2: a family that saves up ---

func test_family_site_says_what_it_saves_for(t) -> void:
	var s = _town(true)
	var c = s.colony
	var cit = c.cit_host.cit
	var hid := int(c.agents[0].hh)
	t.check(hid > 0, "setup: a family (%d)" % hid)
	var b := _site(c, "house", 6, hid)
	var cost: Array = Defs.cost_of(b)
	for r in cost.size():
		cit.hh.claims[hid * Defs.RES_COUNT + r] = 9
	t.check(CH.family_saving_line(s, b) == "", "it has some of each: '%s'" % CH.family_saving_line(s, b))
	cit.hh.claims[hid * Defs.RES_COUNT + R.PLANKS] = 0
	var want := "This family is saving up for planks (0 of %d)." % int(cost[R.PLANKS])
	t.check(int(cost[R.PLANKS]) > 0 and CH.family_saving_line(s, b) == want, "'%s', want '%s'" % [CH.family_saving_line(s, b), want])
	b["own"] = 0
	t.check(CH.family_saving_line(s, b) == "", "the town's own site does not say it")

# --- 16: the speed line and a tall panel ---

func scene_test_speed_line_keeps_off_a_tall_panel(t) -> void:
	var keep: int = GameTheme.ui_scale
	for vp: Vector2i in SIZES:
		var h := PF.new()
		var m = h._main_at(t, vp)
		m.hud_survival.close_help()
		var b := _site(m.sim.colony, "sawmill", 6)
		b.done = true
		var hc = m.hud_colony
		for share: float in [0.3, 0.72, 0.9]:
			hc.panel.custom_minimum_size = Vector2(hc.panel.custom_minimum_size.x, vp.y * share)
			m.select_building(int(b.id))
			for i in 4:
				m._process(0.3)
				PF._sort(hc.root)
				PF._sort(m.hud.root)
				hc._place_panel()
			m._process(0.05)
			PF._sort(m.hud.root)
			var pr: Rect2 = hc.panel.get_global_rect()
			t.check(hc.panel.visible and pr.has_area(), "%s x%.2f: the panel is up" % [vp, share])
			t.check(m.hud.status_label.get_global_rect().has_area() and not m.hud.status_label.get_global_rect().intersects(pr),
				"%s x%.2f: the speed line %s is off the panel %s" % [vp, share, m.hud.status_label.get_global_rect(), pr])
		h._drop(m, keep)

# --- 20: a new world ---

func test_a_new_world_is_not_nearly_full(t) -> void:
	for cit in [false, true]:
		var c = _town(cit).colony
		t.check(SH.storage_word(c, SH.goods_room(c)) == "", "citizens %s: '%s' with %d of %d free" % [cit,
			SH.storage_word(c, SH.goods_room(c)), SH.goods_room(c), c.capacity()])
		t.check(SH.storage_word(c, c.capacity() / 20) == "Nearly full", "5%% free is nearly full")

# --- 19: the Economy screen's words ---

func test_gdp_tile_says_its_first_day(t) -> void:
	var Ov = load("res://ui/econ/page_overview.gd")
	var w := {"day": 7, "day_time": 10 * DE.HOUR_TICKS}
	var s := {"h": 0, "ind": {"gdp_y": 0}, "stats": {"days": 0}}
	t.check(Ov.gdp_day(null, s) == 0, "no world: no day")
	t.check(Ov.gdp_day(w, s) == 7 + DE.YEAR_DAYS, "chartered now: day %d" % Ov.gdp_day(w, s))
	s.h = 5 * DE.HOURS_PER_DAY
	s.stats.days = 5
	t.check(Ov.gdp_day(w, s) == 7 + DE.YEAR_DAYS - 5, "five days on: day %d" % Ov.gdp_day(w, s))
	s.h = 5 * DE.HOURS_PER_DAY + 9     # the charter came at hour 1 of its day: the year ends at hour 1 too
	t.check(Ov.gdp_day(w, s) == 7 + DE.YEAR_DAYS - 5, "mid day: day %d" % Ov.gdp_day(w, s))
	var c: Array = Ov.gdp_card(s, 14)
	t.check(String(c[0]) == "Not yet" and String(c[1][0]) == "from day 14" and String(c[3]).contains("from Day 14"), "%s" % [c])
	t.check(Ov.fit_sub("Not yet", c[1]).ends_with("day 14"), "it fits beside the value: '%s'" % Ov.fit_sub("Not yet", c[1]))

func test_official_styles_in_plain_words(t) -> void:
	var OF = load("res://sim/econ/officials.gd")
	var Pg = load("res://ui/econ/page_officials.gd")
	var Px = load("res://ui/theme/pixel_font.gd")
	for role in OF.STYLES:
		for st in OF.STYLES[role]:
			var w: String = EUI.style_text(String(st))
			t.check(w != "" and not w in ["hawk", "dove", "austere", "permissive", "interventionist"], "%s: '%s'" % [st, w])
			var line := "%s, 188.88 PTR a day" % w
			t.check(Px.text_width(line) <= Pg.CAND_W, "'%s' fits its shortlist card (%d of %d)" % [line, Px.text_width(line), Pg.CAND_W])
			if EUI.STYLE_WORDS.has(st):
				t.check(Px.text_width(w) <= int(Pg.COLS[3][1]), "'%s' fits its column (%d)" % [w, Px.text_width(w)])
	for st in EUI.STYLE_WORDS:
		var known := false
		for role in OF.STYLES:
			known = known or (st in OF.STYLES[role])
		t.check(known, "'%s' is a style of the sim" % st)
