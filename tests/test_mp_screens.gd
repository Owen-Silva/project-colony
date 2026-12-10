extends RefCounted
## Lane MP-UI s1b: the trade, tech, automation, waypoint, families, government, overview, charter, economy-source,
## building-crew and landing-laws screens read MY colony / trade / explore / families / orders / hero through
## ui/contract.gd (Contract.me). Two players whose colonies differ: me_override = 1 shows player 1's; me_override = -1
## (no session) and a one-player world show player 0's, i.e. today's compat reads.
## Every test resets Contract.me_override = -1 (and Sim.citizens_new_worlds = false) before it returns.

const Sim = preload("res://sim/sim.gd")
const Defs = preload("res://sim/defs.gd")
const Explore = preload("res://sim/explore.gd")
const Charter = preload("res://sim/charter.gd")
const UiApi = preload("res://sim/citizens/ui_api.gd")
const Contract = preload("res://ui/contract.gd")
const TradeScreen = preload("res://ui/trade_screen.gd")
const TechScreen = preload("res://ui/tech_screen.gd")
const AutomationPanel = preload("res://ui/automation_panel.gd")
const WaypointDialog = preload("res://ui/waypoint_dialog.gd")
const FamiliesPanel = preload("res://ui/families_panel.gd")
const GovScreen = preload("res://ui/gov_screen.gd")
const Overview = preload("res://ui/overview.gd")
const CharterPanel = preload("res://ui/charter_panel.gd")
const EconSource = preload("res://ui/econ/econ_source.gd")
const BldgCrew = preload("res://ui/bldg_crew.gd")
const LandingLaws = preload("res://ui/landing_laws.gd")

const R = Defs.Res
const SEED := 4242

## Two players (as tests/test_mp_hud.gd): player 0 holds 11 logs, player 1 holds 37.
static func _duo(t):
	var s = Sim.new()
	s.new_game(SEED)
	var p = s.add_player("Sam", "Free Folk", 1)
	if p == null:
		var h: Vector2i = s.players[0].colony.home
		p = s.add_player("Sam", "Free Folk", 1, s.find_landing(posmod(h.x + 400, Defs.WORLD_W), h.y))
	t.check(p != null and s.players.size() == 2, "a second player landed")
	if p == null:
		return null
	s.colony.stock[R.LOGS] = 11
	s.players[1].colony.stock[R.LOGS] = 37
	return s

func test_mp_screens_contract_parts_follow_me(t) -> void:
	var s = _duo(t)
	if s == null:
		return
	var p1 = s.players[1]
	t.check(p1.trade != null and p1.explore != null and p1.families != null, "player 1 has trade, explore and families")
	Contract.me_override = 1
	t.check(Contract.trade(s) == p1.trade and Contract.trade(s) != s.trade, "trade is player 1's")
	t.check(Contract.explore(s) == p1.explore and Contract.explore(s) != s.explore, "explore is player 1's")
	t.check(Contract.families(s) == p1.families and Contract.families(s) != s.families, "families are player 1's")
	t.check(Contract.orders(s) == p1.orders and Contract.orders(s) != s.orders, "orders are player 1's")
	Contract.me_override = -1
	t.check(Contract.trade(s) == s.trade and Contract.explore(s) == s.explore and Contract.families(s) == s.families
		and Contract.orders(s) == s.orders, "override off: the compat trade / explore / families / orders")

func test_mp_screens_econ_source_and_automation(t) -> void:
	var s = _duo(t)
	if s == null:
		return
	var c1 = s.players[1].colony
	var es = EconSource.new()
	es.sim = s
	Contract.me_override = 1
	var want1 = c1.econ if "econ" in c1 else null
	t.check(is_same(es.econ(), want1), "econ source: player 1's economy facade")
	Contract.me_override = -1
	var want0 = s.colony.econ if "econ" in s.colony else null
	t.check(is_same(es.econ(), want0), "econ source, override off: the compat sim.colony.econ")
	t.check(not c1.buildings.is_empty(), "player 1 has buildings")
	if c1.buildings.is_empty():
		return
	var id1 := int(c1.buildings[0].id)
	var ap = AutomationPanel.new()
	Contract.me_override = 1
	ap.show_building(s, id1)
	t.check(is_same(ap.building(), c1.building(id1)), "automation: building %d is player 1's" % id1)
	Contract.me_override = -1
	t.check(is_same(ap.building(), s.colony.building(id1)), "automation, override off: building %d from sim.colony" % id1)
	ap.free()

func test_mp_screens_tech_follows_me(t) -> void:
	var s = _duo(t)
	if s == null:
		return
	var t1 = s.players[1].colony.tech
	t.check(t1 != s.colony.tech, "each colony has its own tech")
	t1.current = "roads"
	t1.queue = ["roads"]
	s.colony.tech.current = ""
	s.colony.tech.queue = []
	var ts = TechScreen.new()
	var got: Array = []
	ts.command.connect(func(cmd: Dictionary): got.append(cmd))
	Contract.me_override = 1
	ts.refresh(s)
	ts.stop_research()
	ts.clear_queue()
	t.check(got.size() == 2, "me 1: player 1 researches roads with a queue: stop + clear sent (%d)" % got.size())
	got.clear()
	Contract.me_override = -1
	ts.refresh(s)
	ts.stop_research()
	ts.clear_queue()
	t.check(got.is_empty(), "me 0: player 0 researches nothing: nothing sent (%d)" % got.size())
	ts.free()

func test_mp_screens_waypoint_follows_me(t) -> void:
	var s = _duo(t)
	if s == null:
		return
	var e1 = s.players[1].explore
	var n := Explore.WP_COLORS.size()
	e1.wp_next = int(s.explore.wp_next) + 2
	var d = WaypointDialog.new()
	Contract.me_override = 1
	d.open_new(s, 123, 45)
	t.check(d.color == posmod(int(e1.wp_next) - 1, n), "me 1: colour from player 1's waypoint count: %d" % d.color)
	t.check(d.edit.text == WaypointDialog.default_name(e1), "me 1: name numbered by player 1's waypoints: %s" % d.edit.text)
	d.close()
	# the distance is from MY hero: player 1's hero at one tile, the compat hero far away
	var h1 = s.players[1].hero
	var at := Vector2i(posmod(int(h1.x) / Defs.SUB + 300, Defs.WORLD_W), clampi(int(h1.y) / Defs.SUB, 0, Defs.WORLD_H - 1))
	s.hero_x = posmod(int(h1.x) + 1000 * Defs.SUB, Defs.WORLD_W * Defs.SUB)   # the compat hero: far from player 1's
	s.hero_y = int(h1.y)
	var d1 := Explore.wp_offset(float(h1.x) / Defs.SUB, float(h1.y) / Defs.SUB, {"x": at.x, "y": at.y}).length()
	var d0 := Explore.wp_offset(float(s.hero_x) / Defs.SUB, float(s.hero_y) / Defs.SUB, {"x": at.x, "y": at.y}).length()
	t.check(roundi(d1) != roundi(d0), "the two heroes are at different distances: %d vs %d" % [roundi(d1), roundi(d0)])
	var txt1 := WaypointDialog.info_text(s, at)
	t.check(txt1.ends_with("%d t away" % roundi(d1)), "me 1: distance from player 1's hero: %s" % txt1)
	Contract.me_override = -1
	var txt0 := WaypointDialog.info_text(s, at)
	t.check(txt0.ends_with("%d t away" % roundi(d0)), "me 0: distance from the compat hero: %s" % txt0)
	d.open_new(s, 123, 45)
	t.check(d.color == posmod(int(s.explore.wp_next) - 1, n), "me 0: colour from sim.explore: %d" % d.color)
	d.close()
	d.free()

func test_mp_screens_families_and_gov_policy(t) -> void:
	var s = _duo(t)
	if s == null:
		return
	var f1 = s.players[1].families
	if f1 == null:
		t.check(false, "player 1 has no families")
		return
	f1.policy = "closed"
	s.families.policy = "open"
	var p = FamiliesPanel.new()
	Contract.me_override = 1
	p.setup(s)
	p.refresh(s)
	t.check(p.shown_policy() == "closed", "me 1: families card shows player 1's policy: %s" % p.shown_policy())
	var b1: Dictionary = f1.bands(s.players[1].colony)
	var l: Label = p.find_child("Band_adults", true, false)
	t.check(l != null and l.text == str(int(b1.get("adults", 0))), "me 1: adults band is player 1's: %s" % (l.text if l else "<none>"))
	var gs = GovScreen.new()
	t.check(gs.law_buttons.has("immigration"), "gov screen has the immigration law")
	if gs.law_buttons.has("immigration"):
		gs._refresh_laws(s)
		t.check((gs.law_buttons.immigration.closed as Button).button_pressed and not (gs.law_buttons.immigration.open as Button).button_pressed,
			"me 1: gov immigration shows player 1's 'closed'")
	Contract.me_override = -1
	p.refresh(s)
	t.check(p.shown_policy() == "open", "me 0: families card shows the compat policy: %s" % p.shown_policy())
	if gs.law_buttons.has("immigration"):
		gs._refresh_laws(s)
		t.check((gs.law_buttons.immigration.open as Button).button_pressed and not (gs.law_buttons.immigration.closed as Button).button_pressed,
			"me 0: gov immigration shows the compat 'open'")
	gs.free()
	p.free()

func test_mp_screens_overview_follows_me(t) -> void:
	var s = _duo(t)
	if s == null:
		return
	var c1 = s.players[1].colony
	t.check(int(c1.stock_total()) != int(s.colony.stock_total()), "the two colonies hold different totals")
	var ov = Overview.new()
	Contract.me_override = 1
	ov.open(s)
	ov.refresh(s)
	t.check(ov.values["Stored"].text == "%d / %d" % [c1.stock_total(), c1.capacity()], "me 1: stored is player 1's: %s" % ov.values["Stored"].text)
	t.check(ov.values["Colonists"].text == str(c1.population()), "me 1: colonists are player 1's: %s" % ov.values["Colonists"].text)
	Contract.me_override = -1
	ov.refresh(s)
	t.check(ov.values["Stored"].text == "%d / %d" % [s.colony.stock_total(), s.colony.capacity()], "me 0: stored is compat: %s" % ov.values["Stored"].text)
	ov.close()
	ov.free()

func test_mp_screens_charter_follows_me(t) -> void:
	var s = _duo(t)
	if s == null:
		return
	var c1 = s.players[1].colony
	t.check(c1.buildings.size() > 0, "player 1's colony starts with a building to stand in for a hall")
	if c1.buildings.is_empty():
		return
	# Free land near a fresh home is not guaranteed, so dress an existing building up as a finished hall.
	var hall: Dictionary = c1.buildings[0]
	var id: int = int(hall.id)
	var was_kind = hall.kind
	var was_done = hall.done
	hall.kind = Charter.KIND
	hall.done = true
	var cp = CharterPanel.new()
	Contract.me_override = 1
	cp.show_building(s, id)
	t.check(cp.visible, "me 1: the hall panel shows for player 1's hall")
	Contract.me_override = -1
	cp.refresh(s)
	var b0 = s.colony.building(id)
	var want: bool = b0 != null and String(b0.kind) == Charter.KIND and bool(b0.done)
	t.check(not want, "ids are world-unique: sim.colony has no finished hall %d" % id)
	t.check(cp.visible == want, "me 0: the panel follows sim.colony's building %d (%s)" % [id, want])
	hall.kind = was_kind
	hall.done = was_done
	cp.free()

func test_mp_screens_bldg_crew_and_landing(t) -> void:
	var s = _duo(t)
	if s == null:
		return
	Contract.me_override = 1
	t.check(BldgCrew._cit_col(s) == null and BldgCrew.add_pick(s, 1) == {"aid": 0, "why": ""}, "me 1, citizens off: no crew")
	Contract.me_override = -1
	t.check(BldgCrew._cit_col(s) == null and not UiApi.on(s), "me 0, citizens off: as UiApi.on")
	# landing card camera: the view is shifted toward MY home
	var c1 = s.players[1].colony
	var tp := float(Defs.TILE_PX)
	var home1 := Vector2((c1.home.x + 0.5) * tp, (c1.home.y + 0.5) * tp)
	var home0 := Vector2((s.colony.home.x + 0.5) * tp, (s.colony.home.y + 0.5) * tp)
	t.check(home1 != home0, "the two homes differ")
	var ll = LandingLaws.new()
	ll.sim_getter = func(): return s
	ll._open = true
	ll.free_rect = Rect2(0, 0, 200, 100)
	Contract.me_override = 1
	var at1: Vector2 = ll.camera_shift(0.016, 1.0, home1)
	var off1: Vector2 = ll.camera_shift(0.016, 1.0, home0)
	Contract.me_override = -1
	var at0: Vector2 = ll.camera_shift(0.016, 1.0, home0)
	t.check(at1.is_equal_approx(at0), "hero on MY home -> the same shift for me 1 and me 0: %s vs %s" % [at1, at0])
	t.check(not off1.is_equal_approx(at1), "me 1: the shift is toward player 1's home, not player 0's")
	ll.free()

func test_mp_screens_single_player_equals_compat(t) -> void:
	Contract.me_override = -1
	Sim.citizens_new_worlds = true
	var s = Sim.new()
	s.new_game(SEED)
	Sim.citizens_new_worlds = false
	t.check(Contract.me(s) == 0 and Contract.colony(s) == s.colony and Contract.trade(s) == s.trade
		and Contract.explore(s) == s.explore and Contract.families(s) == s.families and Contract.orders(s) == s.orders,
		"N=1: every Contract part is the compat field")
	Contract.me_override = 1                # out of range in a one-player world: still player 0
	t.check(Contract.me(s) == 0 and Contract.trade(s) == s.trade, "N=1: an out-of-range override falls back to 0")
	t.check(is_same(BldgCrew._cit_col(s), s.colony if UiApi.on(s) else null), "N=1 citizens: crew colony as UiApi.on")
	var ov = Overview.new()
	ov.open(s)
	ov.refresh(s)
	t.check(ov.values["Stored"].text == "%d / %d" % [s.colony.stock_total(), s.colony.capacity()], "N=1: stored == compat")
	ov.close()
	ov.free()
	var es = EconSource.new()
	es.sim = s
	t.check(is_same(es.econ(), s.colony.econ if "econ" in s.colony else null), "N=1: econ source == compat")
	Contract.me_override = -1

## The trade screen inside the tree (its layout reads the viewport).
func scene_test_mp_screens_trade_follows_me(t) -> void:
	var s = _duo(t)
	if s == null:
		return
	var tr1 = s.players[1].trade
	if tr1 == null:
		t.check(false, "player 1 has no trade")
		return
	tr1.keep[R.LOGS] = 25
	s.trade.keep[R.LOGS] = -1
	tr1.sell[R.LOGS] = not bool(s.trade.sell[R.LOGS])
	var ts = TradeScreen.new()
	t.root.add_child(ts)
	Contract.me_override = 1
	ts.open(s)
	ts.refresh(s)
	var L: Dictionary = ts.levers[R.LOGS]
	t.check((L.have as Label).text == TradeScreen.have_text(37), "me 1: have logs is player 1's 37: %s" % (L.have as Label).text)
	t.check((L.keep as Label).text == TradeScreen.keep_text(25), "me 1: keep logs is player 1's 25: %s" % (L.keep as Label).text)
	t.check(ts.menu_unlocked() == tr1.any_met(), "me 1: trade unlock follows player 1's contacts")
	var got: Array = []
	ts.command.connect(func(cmd: Dictionary): got.append(cmd))
	ts._on_sell(R.LOGS)
	t.check((L.sell as Button).button_pressed == bool(tr1.sell[R.LOGS]) and got.size() == 1, "me 1: sell lever shows player 1's")
	Contract.me_override = -1
	ts.refresh(s)
	L = ts.levers[R.LOGS]
	t.check((L.have as Label).text == TradeScreen.have_text(11), "me 0: have logs is compat 11: %s" % (L.have as Label).text)
	t.check((L.keep as Label).text.begins_with("auto"), "me 0: keep logs is compat auto: %s" % (L.keep as Label).text)
	t.check(ts.menu_unlocked() == s.trade.any_met(), "me 0: trade unlock follows the compat trade")
	ts.queue_free()
