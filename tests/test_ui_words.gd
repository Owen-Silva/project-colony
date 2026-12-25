extends RefCounted
## Lane ui-words: screens that said the wrong thing (qa-1221-play findings). Every test presses the real control and
## compares the words on it with the sim.

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const Tech = preload("res://sim/tech.gd")
const B = preload("res://sim/army/barracks.gd")
const Commands = preload("res://sim/commands.gd")
const Walls = preload("res://sim/army/walls.gd")
const Contract = preload("res://ui/contract.gd")
const GameTheme = preload("res://ui/game_theme.gd")
const LK5 = preload("res://tests/test_look_lk5.gd")
const ArmyScreen = preload("res://ui/army_screen.gd")
const OP = preload("res://tests/test_outposts_port.gd")
const Charter = preload("res://sim/charter.gd")
const CharterPanel = preload("res://ui/charter_panel.gd")
const Sandbox = preload("res://sim/sandbox.gd")
const Charter2T = preload("res://tests/test_charter2.gd")
const PayT = preload("res://tests/test_econ_pay.gd")
const EconScreen = preload("res://ui/econ/econ_screen.gd")
const EUI = preload("res://ui/econ/econ_ui.gd")
const DE = preload("res://sim/econ/defs_econ.gd")
const CitT = preload("res://tests/test_citizens_charter.gd")
const CrewWageT = preload("res://tests/test_crew_wage.gd")

static func _army(t, s):
	var scr = ArmyScreen.new()
	t.root.add_child(scr)
	scr.open(s)
	return scr

static func _press(scr, name: String) -> bool:
	var b = scr.root.find_child(name, true, false)
	if b == null or b.disabled:
		return false
	b.pressed.emit()
	return true

## Every text under n, one per line.
static func _all_text(n: Node) -> String:
	var out := ""
	if (n is Label or n is Button) and String(n.text) != "":
		out = String(n.text) + "\n"
	for k in n.get_children():
		out += _all_text(k)
	return out

## tech id -> the name on its card, from the Research window's own list.
static func _cards() -> Dictionary:
	var out := {}
	for d in Tech.NODES + Tech.JOBS_NODES + Tech.TRANSPORT_NODES + Tech.NAVY_NODES + Tech.SPACE_NODES:
		out[String(d.id)] = String(d.name)
	return out

# --- 5: a lock names the research card, never its id ---------------------------------------------------------

func scene_test_ui_words_army_locks_name_the_card(t) -> void:
	var cards := _cards()
	t.check(cards["radar_aa"] == "Radar and AA" and cards["shipbuilding_heavy"] == "Heavy shipbuilding", "the cards' names")
	var d := OP.claim_docks()            # a finished home dock: the Ships rows show, no research done
	var s = d[0]
	var scr = _army(t, s)
	var seen := 0
	for row in B.CLASSES:
		var tech := String(row.get("tech", ""))
		if tech == "":
			continue
		var want := "" if s.colony.tech.unlocked(tech) else "Research %s first" % cards[tech]
		t.check(scr._locked(tech) == want, "%s: '%s' (want '%s')" % [row.id, scr._locked(tech), want])
		var b = scr.root.find_child("Cls_" + String(row.id), true, false)
		if b != null and want != "":
			seen += 1
			t.check(b.disabled and b.tooltip_text == want, "the %s button says '%s'" % [row.id, b.tooltip_text])
	t.check(seen >= 2, "locked ship buttons on the screen: %d" % seen)
	for era in [1, 2]:
		var line: String = ArmyScreen.era_lock(era)
		for id in (Tech.ERA_1_NODES if era == 1 else Tech.ERA_2_NODES):
			t.check(line.contains(cards[String(id)]), "era %d names %s: %s" % [era, cards[String(id)], line])
	scr.queue_free()

# --- 6: Army > Defences lists every defence the Build menu lists ---------------------------------------------

func scene_test_ui_words_army_lists_all_defences(t) -> void:
	var s = Sim.new()
	s.new_game(4242)
	s.step()
	var cards := _cards()
	var scr = _army(t, s)
	t.check(_press(scr, "Tab_%s" % ArmyScreen.TABS[ArmyScreen.T_DEFENCES]), "the Defences tab")
	for e in Contract.catalog_defence():
		var id := String(e.id)
		var b = scr.root.find_child("Place_" + id, true, false)
		t.check(b != null, "Defences has a %s row, like the Build menu" % id)
		if b == null or id == Contract.LANDMINE:
			continue
		var words := _all_text(b.get_parent())
		t.check(words.contains(String(e.name)), "%s row is named %s" % [id, e.name])
		var tech := String(e.tech)
		var open: bool = tech == "" or s.colony.tech.unlocked(tech)
		t.check(b.disabled == not open, "%s: Place is %s" % [id, "off" if b.disabled else "on"])
		if not open:
			t.check(words.contains("Research %s first" % cards[tech]) and Contract.locked_text(s, id) == "Research %s first" % cards[tech],
				"%s says what to research: %s" % [id, words.replace("\n", " | ")])
	# The research done: the five open, and Place sends that very kind.
	for n in ["fortification", "naval_yards", "radar_aa", "rocketry"]:
		s.colony.tech.unlock(n)
	scr._refresh(true)
	var got := []
	scr.place.connect(func(k): got.append(k))
	for id in ["at_gun", "coastal_gun", "aa_gun", "radar_post", "sky_launcher"]:
		if not scr.root.visible:
			scr.open(s)
			_press(scr, "Tab_%s" % ArmyScreen.TABS[ArmyScreen.T_DEFENCES])
		t.check(_press(scr, "Place_" + id), "%s: Place works once researched" % id)
	t.check(got == ["at_gun", "coastal_gun", "aa_gun", "radar_post", "sky_launcher"], "Place sends them: %s" % [got])
	scr.queue_free()

## Four more rows make the Defences list scroll: every Place button still ends left of the scroll bar.
func scene_test_ui_words_place_buttons_clear_the_bar(t) -> void:
	var keep := GameTheme.ui_scale
	var s = Sim.new()
	s.new_game(4242)
	s.step()
	for vp: Vector2 in [Vector2(1280, 720), Vector2(1920, 1080)]:
		var k: int = GameTheme.scale_for(vp)
		var scr = ArmyScreen.new()        # its GameTheme.apply guesses the scale from the test window: set k after
		t.root.add_child(scr)
		GameTheme.ui_scale = k
		scr.root.theme = GameTheme.get_theme(k)
		GameTheme.rescale_tree(scr.root)
		scr._restyle(k)
		scr.open(s)
		_press(scr, "Tab_%s" % ArmyScreen.TABS[ArmyScreen.T_DEFENCES])
		scr.fit_to(vp)
		LK5._sort_tree(scr.root)
		LK5._sort_tree(scr.root)
		var bar: ScrollBar = scr.scroll.get_v_scroll_bar()
		t.check(bar.visible, "%s: the list scrolls" % vp)
		# The bar is placed by a deferred call (no frame runs here): find its left edge as test_look_lk5 does.
		var bm: int = scr.scroll.get_theme_constant(&"scrollbar_margin_right")
		if bm < 0:
			bm = int(scr.scroll.get_theme_stylebox(&"panel").get_margin(SIDE_RIGHT))
		var bar_l: float = scr.scroll.get_global_rect().end.x - bm - bar.get_combined_minimum_size().x
		var n := 0
		for b in scr.body.find_children("Place_*", "Button", true, false):
			n += 1
			t.check(b.get_global_rect().end.x <= bar_l, "%s: %s ends at %.0f, the bar starts at %.0f" % [
				vp, b.name, b.get_global_rect().end.x, bar_l])
		t.check(n == Contract.catalog_defence().size(), "%s: %d Place buttons" % [vp, n])
		scr.free()
	GameTheme.ui_scale = keep

## The AT gun a menu now offers is one the rules build: refused before its research, standing after it.
func test_ui_words_at_gun_can_be_built(t) -> void:
	var s = Sim.new()
	s.new_game(4242)
	s.step()
	var c = s.colony
	for i in Defs.RES_COUNT:
		c.stock[i] = 500
	var at := Vector2i(-1, -1)
	for r in range(4, 14):
		if s._wall_tile_why(c, c.home.x + r, c.home.y) == "":
			at = Vector2i(c.home.x + r, c.home.y)
			break
	t.check(at.x >= 0, "a free tile by the camp")
	for researched in [false, true]:
		if researched:
			c.tech.unlock("fortification")
		var cmd: Dictionary = Commands.wall(int(s.tick), at.x, at.y, at.x, at.y, "at_gun")
		s.enqueue(cmd)
		s.apply_due()
		var there := 1 if int(c.walls.kind_at(at.x, at.y)) == Walls.AT_GUN else 0
		t.check(there == (1 if researched else 0), "researched %s: %d AT guns" % [researched, there])

# --- Fix 2: the taxes are said before you sign ----------------------------------------------------------------------

## A finished Town Hall by the home stores (the one already there, or a new one); 0 = no room.
static func _finished_hall(s) -> int:
	var c = s.colony
	for b in c.buildings:
		if b.done and String(b.kind) == Charter.KIND:
			return int(b.id)
	c.tech.unlock("civics")
	var p: Vector2i = Sandbox._spot(s, Charter.KIND, c.home)
	var id: int = c.place_checked(Charter.KIND, p.x, p.y) if p.x >= 0 else 0
	if id != 0:
		c.debug_complete(id)
	return id

static func _wages_text(cls: Array) -> String:
	var lo := int(cls.min())
	var hi := int(cls.max())
	return _pct(hi) if lo == hi else "%s to %s" % [_pct(lo), _pct(hi)]

static func _pct(bp: int) -> String:
	return ("%d%%" % (bp / 100)) if bp % 100 == 0 else "%.1f%%" % (bp / 100.0)

## Press Sign, read the text, sign, and compare the text with the taxes the sim really starts with.
func _charter_taxes(t, s, id: int, tag: String) -> void:
	var c = s.colony
	var cp = CharterPanel.new()
	t.root.add_child(cp)
	var sent: Array = []
	cp.command.connect(func(cmd: Dictionary): sent.append(cmd))
	cp.show_building(s, id)
	t.check(not cp.info.text.contains("% on wages"), "%s: no taxes before the question" % tag)
	var h0: int = s.state_hash()
	var us := Time.get_ticks_usec()
	cp.sign_btn.pressed.emit()
	print("UIWORDS charter dry run %s: %.1f ms" % [tag, (Time.get_ticks_usec() - us) / 1000.0])
	var asked: String = cp.info.text
	t.check(s.state_hash() == h0 and not Charter.chartered(c), "%s: asking changes nothing in the sim" % tag)
	t.check(cp.confirm_row.visible and cp.info.get_index() < cp.confirm_row.get_index(), "%s: the taxes are above Sign it" % tag)
	cp.yes_btn.pressed.emit()
	t.check(sent.size() == 1, "%s: Sign it sends the charter" % tag)
	if sent.is_empty():
		cp.free()
		return
	sent[0].tick = s.tick
	s._apply(sent[0])
	t.check(Charter.chartered(c), "%s: signed" % tag)
	if Charter.chartered(c):
		var g = c.econ.gov
		var want := "Taxes start at once: %s on wages, %s on business profit, %s on sales and %s a year on land." % [
			_wages_text(Array(g.tax_cls)), _pct(g.tax[1]), _pct(g.tax[2]), _pct(g.tax[3])]
		t.check(asked.contains(want), "%s: the question names the sim's taxes: '%s' in '%s'" % [tag, want, asked])
	cp.free()

func scene_test_ui_words_charter_says_the_taxes(t) -> void:
	var s = Charter2T._sim()
	_charter_taxes(t, s, _finished_hall(s), "plain town")

func scene_test_ui_words_charter_says_the_taxes_citizens(t) -> void:
	var s = CitT._town(PayT.SEED)
	while s.tick < 600 or s.tick % 750 != 5:
		s.step()
	var id := _finished_hall(s)
	t.check(id != 0, "citizens town: a finished hall")
	if id != 0:
		_charter_taxes(t, s, id, "citizens town")

## "Hold left click to remove" is about the building: gone while the charter asks, and while a building is in hand.
func scene_test_ui_words_charter_no_remove_hint(t) -> void:
	var m = Charter2T.new()._main_at(t, Vector2i(1280, 720))
	var s = m.sim
	var id := _finished_hall(s)
	var h = m.hud_colony
	h.show_building(s, id)
	t.check(h._hint.visible, "hall open: the remove hint shows")
	h.charter.sign_btn.pressed.emit()
	t.check(h.charter.confirm_row.visible and not h._hint.visible, "asking: no remove hint under Sign it")
	h.show_building(s, id)
	t.check(not h._hint.visible, "asking: still none after a refresh")
	h.charter.no_btn.pressed.emit()
	t.check(h._hint.visible and h.charter.sign_btn.visible, "Not yet: the hint is back")
	m.set_hand("house")
	h.show_building(s, id)
	t.check(not h._hint.visible, "a building in hand: no remove hint")
	h.charter.sign_btn.pressed.emit()
	t.check(not h._hint.visible, "in hand and asking: none")
	h.charter.no_btn.pressed.emit()
	m.set_hand("")
	h.show_building(s, id)
	t.check(h._hint.visible, "empty hand: the hint is back")
	m.get_parent().queue_free()

# --- Fix 3: the Advisor fits the tax rate ---------------------------------------------------------------------------

## The live town, taxes set on the real Taxes & levers page (steppers + Apply), read on the real Overview.
func scene_test_ui_words_advisor_high_tax(t) -> void:
	var s = _signed_town()
	var e = s.colony.econ
	var scr = EconScreen.new()
	t.root.add_child(scr)
	scr.command.connect(func(cmd: Dictionary): s._apply(cmd))
	scr.open(s)
	for want_bp in [1500, 6000]:
		scr.use_fake({})
		scr.show_page("levers")
		scr.refresh_current()
		var pg = scr.pages.levers
		var st = pg.lv.inc_all.st
		for i in 200:
			var d: int = want_bp - int(pg.lv.inc_all.st.value)
			if d == 0:
				break
			st.nudge(signi(d))
		var ap: Button = pg.find_child("TaxApply", true, false)
		if not ap.disabled:
			ap.pressed.emit()
		t.check(int(e.gov.tax[0]) == want_bp, "the page set the income tax to %d (sim %d)" % [want_bp, int(e.gov.tax[0])])
		e._snap_dirty = true
		var sn: Dictionary = e.snapshot().duplicate(true)      # the live numbers, with a town in the red
		sn.gov.budget["bal_rate"] = -400000000
		sn.gov.budget["rate_days"] = 5
		sn.gov.payroll_day = 1000000
		sn.ind.treasury = 5000000
		scr.use_fake(sn)
		scr.show_page("overview")
		scr.refresh_current()
		var line: String = scr.pages.overview.advice[0].text
		t.check(line.begins_with("Budget "), "the first line is the budget: '%s'" % line)
		if want_bp == 6000:
			t.check(not line.contains("raise a tax") and line.contains("tax is") and line.contains("cut public wages"),
				"tax at %s: cut spending or grow, never raise: '%s'" % [EUI.pct(int(e.gov.tax[0])), line])
		else:
			t.check(line.contains("raise a tax"), "tax at %s: raising it is fair advice: '%s'" % [EUI.pct(int(e.gov.tax[0])), line])
		sn = sn.duplicate(true)
		sn.gov.budget["in_arrears"] = true
		scr.use_fake(sn)
		scr.refresh_current()
		line = scr.pages.overview.advice[0].text
		t.check(line.begins_with("Behind on the bills") and line.contains("raise taxes") == (want_bp < 4000)
			and (want_bp < 4000 or line.contains(EUI.pct(int(e.gov.tax[0])))), "behind on the bills, tax %d: '%s'" % [want_bp, line])
	scr.get_parent().remove_child(scr)
	scr.free()

static func _signed_town():
	var s = Charter2T._sim()
	_finished_hall(s)
	Sandbox.charter(s, 30)
	return s

# --- Fix 4: bread short, grain unsold: the Advisor names the missing step ------------------------------------------

## The Advisor's bread line on the real Overview, for the sim as it stands now ("" = none).
static func _bread_line(scr, e, supply: Dictionary, short_bp: int) -> String:
	for g in supply:
		e.market.sup_tot[DE.GOOD_IDS.find(g)] = int(supply[g])
	e.market.short_bp[DE.GOOD_IDS.find("bread")] = short_bp
	e._snap_dirty = true
	scr._poll()
	scr.show_page("overview")
	scr.pages.overview.refresh(e.snapshot())
	for l in scr.pages.overview.advice:
		if l.visible and String(l.text).begins_with("Bread is short"):
			return String(l.text)
	return ""

func scene_test_ui_words_advisor_names_the_missing_step(t) -> void:
	var s = _signed_town()
	var c = s.colony
	var e = c.econ
	var r_wheat := Defs.RES_IDS.find("wheat")
	var r_flour := Defs.RES_IDS.find("flour")
	c.stock[r_flour] = 0
	c.stock[r_wheat] = 0
	var scr = EconScreen.new()
	t.root.add_child(scr)
	scr.open(s)
	var firms: Dictionary = e.snapshot().firms
	for i in firms.kind.size():
		if String(DE.SECTORS[int(firms.kind[i])].kind) in ["mill", "bakery"]:
			t.check(false, "the test town has a private %s: pick another seed" % DE.SECTORS[int(firms.kind[i])].kind)
	var pile := {"wheat": 2505, "flour": 0}
	var head := "Bread is short and 2,505 wheat is unsold: "
	t.check(_bread_line(scr, e, pile, 0) == "", "bread is not short: no line")
	t.check(_bread_line(scr, e, {"wheat": 0, "flour": 0}, 4000) == "", "no pile: nothing is claimed")
	var got := _bread_line(scr, e, pile, 4000)
	t.check(got == head + "there is no mill. Build one.", "no mill: '%s'" % got)
	var p: Vector2i = Sandbox._spot(s, "mill", c.home)
	var id: int = c.place_checked("mill", p.x, p.y)
	t.check(id != 0, "a mill site at %s" % p)
	if id == 0:
		return
	var mill = null
	for b in c.buildings:
		if int(b.id) == id:
			mill = b
	got = _bread_line(scr, e, pile, 4000)
	t.check(got == head + "the mill is not finished yet.", "a site: '%s'" % got)
	c.debug_complete(id)
	mill.workers = 0
	got = _bread_line(scr, e, pile, 4000)
	t.check(got == head + "the mill has no workers. Add some.", "0 workers: '%s'" % got)
	mill.workers = 1
	mill.inp[r_wheat] = 0
	mill.inp_inc[r_wheat] = 0
	got = _bread_line(scr, e, pile, 4000)
	t.check(got == head + "none of it reaches the mill.", "workers, no wheat in it: '%s'" % got)
	mill.inp[r_wheat] = 5
	got = _bread_line(scr, e, pile, 4000)
	t.check(got == "", "the mill works: no line ('%s')" % got)
	got = _bread_line(scr, e, {"wheat": 2505, "flour": 300}, 4000)
	t.check(got == "Bread is short and 300 flour is unsold: there is no bakery. Build one.", "flour waits: the bakery is missing: '%s'" % got)
	c.stock[r_flour] = 400
	got = _bread_line(scr, e, {"wheat": 0, "flour": 0}, 4000)
	t.check(got == "Bread is short and 400 flour is in store: there is no bakery. Build one.", "flour in the stores: '%s'" % got)
	t.root.remove_child(scr)
	scr.free()

## Lane v033-join: the Advisor says why the mill has no workers as its row on the Works crew page does (it said "Add
## some." while the row's + was grey). "Add some." stays for a mill the player stopped himself.
func scene_test_ui_words_advisor_says_what_holds_the_crew(t) -> void:
	var s = CrewWageT._town(43, true)      # with families and a works crew (_signed_town has none)
	var c = s.colony
	var e = c.econ
	var host = c.cit_host
	for g in ["wheat", "flour"]:
		c.stock[Defs.RES_IDS.find(g)] = 0
		c.cit.pub[Defs.RES_IDS.find(g)] = 0      # a full public store rests the mill ("Stocked to its line")
	var pile := {"wheat": 2505, "flour": 0}
	var p: Vector2i = Sandbox._spot(s, "mill", c.home)
	var id: int = c.place_checked("mill", p.x, p.y)
	t.check(id != 0, "a mill site at %s" % p)
	if id == 0:
		return
	c.debug_complete(id)
	var mill: Dictionary = c.building(id)
	c.set_workers(id, 0)
	var scr = EconScreen.new()
	t.root.add_child(scr)
	scr.open(s)
	host.held[id] = 0
	var got := _bread_line(scr, e, pile, 4000)
	t.check(got == "Bread is short and 2,505 wheat is unsold: the mill has no workers. Add some.", "stopped by the player: '%s'" % got)
	host.held.erase(id)
	mill["fire"] = 1
	got = _bread_line(scr, e, pile, 4000)
	t.check(got == "Bread is short and the mill has no workers: on fire.", "on fire: '%s'" % got)
	mill["fire"] = 0
	# a public site is open and one of the crew is free: that one builds first
	var q: Vector2i = Sandbox._spot(s, "mill", c.home)
	t.check(c.place_checked("mill", q.x, q.y) != 0, "a second mill site at %s" % q)
	var ids: Array = Array(c.cit.crew_ids())
	for i in ids.size():
		c.agent(int(ids[i])).b = 0 if i == 0 else int(c.buildings[0].id)
	var why: String = host.pub_staff_why(id)
	t.check(ids.size() > 0 and why == "Free crew finish a building first.", "crew %d, the row says '%s'" % [ids.size(), why])
	got = _bread_line(scr, e, pile, 4000)
	t.check(got == "Bread is short and the mill has no workers: free crew finish a building first.", "a site first: '%s'" % got)
	for i in ids.size():
		c.agent(int(ids[i])).b = int(c.buildings[0].id)
	why = host.pub_staff_why(id)
	got = _bread_line(scr, e, pile, 4000)
	var want := "Bread is short and the mill has no workers: all crew are busy" + \
		("; more join at sunrise." if why.contains("sunrise") else ". Add crew places in Works crew.")
	t.check(why.begins_with("All crew are busy") and got == want, "all busy: '%s', the row says '%s'" % [got, why])
	t.root.remove_child(scr)
	scr.free()

## small-5: two mills without workers. One stands on an outpost nobody can get to, its staffing at 0; the line is about the
## other one, so the reason is that one's too ("Add some." stood there while its + was grey).
class TwoMills extends RefCounted:
	var cit_host = self
	var sim = null
	var pid := 0
	var port_host = null
	var rows: Array = []
	func pub_staff_rows() -> Array:
		return rows
	func building(id: int):
		return {"id": id, "kind": "mill", "x": id * 10, "y": 10, "w": 2, "h": 2} if id < 90 else {"id": id, "kind": "outpost"}
	func claim_op(b: Dictionary) -> int:
		return 90 if int(b.id) == 2 else 0
	func _cut_off(x: int, _y: int, _size: Vector2i) -> bool:
		return x == 20

func test_ui_words_reason_is_of_the_mill_they_can_reach(t) -> void:
	var FC = load("res://ui/econ/food_chain.gd")
	var c := TwoMills.new()
	t.check(FC._no_way(c, c.building(2)) and not FC._no_way(c, c.building(1)), "setup: only mill 2 is out of reach")
	var busy := {"id": 1, "kind": "mill", "staff": 0, "want": 2, "why": "All crew are busy: add crew places above."}
	var far := {"id": 2, "kind": "mill", "staff": 0, "want": 0, "why": ""}
	c.rows = [busy, far]
	t.check(FC._crew_why(c, "mill") == busy.why, "the far one is stopped: '%s'" % FC._crew_why(c, "mill"))
	far.want = 2
	far.why = "The crew cannot reach it."
	c.rows = [far, busy]
	t.check(FC._crew_why(c, "mill") == busy.why, "the far one comes first: '%s'" % FC._crew_why(c, "mill"))
	busy.want = 0
	busy.why = ""
	t.check(FC._crew_why(c, "mill") == "", "the near one is stopped by the player: + works")
	c.cit_host = null                     # it holds itself

## Every sentence fits the Advisor's row uncut, with a big number.
func test_ui_words_bread_lines_fit(t) -> void:
	var FC = load("res://ui/econ/food_chain.gd")
	var Over = load("res://ui/econ/page_overview.gd")
	for why in FC.RANK:
		for st in FC.STEPS:
			var l := "Bread is short and 999,999 %s is in store: " % st[1] + String(FC.SAY[why]) % st[0]
			t.check(l.length() <= Over.ADVICE_MAX and Over.cap_line(l) == l, "fits (%d): %s" % [l.length(), l])
	var src := FileAccess.get_file_as_string("res://sim/citizens/host_colony.gd")
	var a := src.find("func pub_staff_why(")
	var said: Array = RegEx.create_from_string('return "([^"]+)"').search_all(src.substr(a, src.find("\nfunc ", a + 10) - a)) \
		.map(func(m): return m.get_string(1))
	t.check(said.size() >= 9, "the row's reasons are read from pub_staff_why (%d)" % said.size())
	for st in FC.STEPS:
		for why: String in said + [FC.SOON, load("res://sim/citizens/host_colony.gd").qual_why(st[0])]:
			if why.contains(" its rock"):
				continue                  # a quarry's
			var l: String = FC.crew_line(st[0], why)
			t.check(l.length() <= Over.BREAD_MAX and Over.cap_line(l, Over.BREAD_MAX) == l, "fits (%d): %s" % [l.length(), l])
			t.check(l.count(":") == 1, "one colon: %s" % l)
	t.check(FC.crew_line("mill", "All crew are busy: add crew places above.")
		== "Bread is short and the mill has no workers: all crew are busy. Add crew places in Works crew.", "the busy crew's line")

# --- Fix 1: Companies N = the rows of the list ------------------------------------------------------------------

func scene_test_ui_words_companies_number_is_the_list(t) -> void:
	var Fake = load("res://tools/econ_ui_fake.gd")
	var scr = EconScreen.new()
	t.root.add_child(scr)
	for sc in ["early", "recession", "crash", "big"]:
		scr.use_fake(Fake.make(sc))
		if not scr._open:
			scr.open(null)
		scr.show_page("business")
		scr.refresh_current()
		var pg = scr.pages.business
		var rows := 0
		for k in pg.rows_box.get_children():
			if String(k.name).begins_with("Firm_") and not k.is_queued_for_deletion():
				rows += 1
		var said := String(pg.jm.firms.text)
		t.check(said.get_slice(" ", 1).replace(",", "").to_int() == rows and rows > 0, "%s: '%s' over %d rows" % [sc, said, rows])
	t.root.remove_child(scr)
	scr.free()

## The Debt number and the owner's name are two words: a gap between them, the columns under their headers as before,
## and every owner text whole.
func scene_test_ui_words_owner_stands_clear_of_debt(t) -> void:
	var Fake = load("res://tools/econ_ui_fake.gd")
	var Page = load("res://ui/econ/page_business.gd")
	var scr = EconScreen.new()
	t.root.add_child(scr)
	scr.use_fake(Fake.make("big"))
	scr.open(null)
	scr.show_page("business")
	scr.refresh_current()
	var k: int = load("res://ui/game_theme.gd").ui_scale
	var seen := 0
	for b in scr.pages.business.rows_box.get_children():
		if not String(b.name).begins_with("Firm_") or b.is_queued_for_deletion():
			continue
		seen += 1
		var h: HBoxContainer = b.get_child(0)
		var wide := (h.get_child_count() - 1) * int(Page.COL_SEP) * k
		for cell in h.get_children():
			wide += int(cell.custom_minimum_size.x)
		t.check(wide == int(Page.ROW_W) * k, "%s: the row is %d px wide, the header %d" % [b.name, wide, int(Page.ROW_W) * k])
		var n := h.get_child_count()
		var gap: Control = h.get_child(n - 2)
		t.check(gap.name == &"OwnerGap" and int(gap.custom_minimum_size.x) + 2 * int(Page.COL_SEP) * k >= 8 * k, "%s: a gap before the owner" % b.name)
		var own: Label = h.get_child(n - 1)
		for said in [own.text, "Private", "Listed", "State", "Gov 12.5%"]:
			var need: float = own.get_theme_font(&"font").get_string_size(said, HORIZONTAL_ALIGNMENT_LEFT, -1, own.get_theme_font_size(&"font_size")).x
			t.check(need <= own.custom_minimum_size.x, "%s: '%s' needs %.0f px of %.0f" % [b.name, said, need, own.custom_minimum_size.x])
	t.check(seen > 0, "%d companies listed" % seen)
	t.root.remove_child(scr)
	scr.free()

# --- 7: a civilization has no name on any screen before I have met it ------------------------------------------

const WV = preload("res://tests/test_worldview.gd")
const CivMarks = preload("res://game/civ_marks.gd")
const TradeScreen = preload("res://ui/trade_screen.gd")
const BorderLayer = preload("res://game/border_layer.gd")

static func _cards_text(scr) -> String:
	var out := ""
	for k in scr.civ_cards:
		out += _all_text(k)
	return out

func scene_test_ui_words_no_name_before_we_meet(t) -> void:
	var s = WV._game()
	var ids: Array = s.civs.civ_ids()
	var a: int = ids[0]
	var b: int = ids[1]
	var an: String = s.civs.civ_name(a)
	var bn: String = s.civs.civ_name(b)
	s.trade.meet(s, a, "explored")
	t.check(Contract.civ_title(s, a) == an and Contract.civ_title(s, b) == "A distant nation", "met '%s', not met '%s'" % [Contract.civ_title(s, a), Contract.civ_title(s, b)])
	s.civs.life.civ[a].cause = "Thriving: full granaries, buying Grain from %s" % bn     # civ_life._mood's own words
	t.check(String(s.trade.summary_of(s, a).cause).contains(bn), "the sim's line names the stranger")
	s.trade.deals.append({"tick": s.tick, "civ": b, "got": {Defs.Res.IRON: 6}, "gave": {Defs.Res.LOGS: 30}, "how": "barter"})
	s.trade.version += 1
	var scr = TradeScreen.new()
	scr.sim = s
	t.root.add_child(scr)
	scr.open(s)
	var said := _cards_text(scr)
	t.check(said.contains(an) and said.contains("buying Grain from a distant nation") and not said.contains(bn), "the card of %s: %s" % [an, said])
	t.check(scr.deal_rows.size() == 1 and _all_text(scr.deal_rows[0]).contains("A distant nation"), "the deal row")
	t.check(not _all_text(scr).contains(bn), "%s is nowhere on the Trade screen" % bn)
	# the land under the cursor, the settlement's sign and the settlement's line in the world
	var sid := -1
	for k in s.civs.sets:
		if int(s.civs.sets[k].civ) == b:
			sid = int(k)
			break
	var m := {"name": s.civs.sets[sid].name, "civ": b, "civ_name": bn, "capital": false, "known": false}
	t.check(CivMarks.note(s, m).begins_with("%s (a distant nation)" % m.name), "map sign: %s" % CivMarks.note(s, m))
	m.capital = true
	t.check(CivMarks.note(s, m).begins_with("%s, capital of a distant nation" % m.name), "capital: %s" % CivMarks.note(s, m))
	var line := Contract.hide_unmet(s, String(s.civs.settlement(sid).line))
	t.check(line.begins_with("%s (a distant nation): " % m.name), "the hover line: %s" % line)
	var site := Vector2i(int(s.civs.sets[sid].x), int(s.civs.sets[sid].y))
	WV._hero_to(s, site.x, site.y)
	s.trade.met.erase(b)                 # walking up is a meeting: take it back, the land stays explored
	var bl = BorderLayer.new()
	t.check(s.civs.owner_at(site.x, site.y) == b, "the site is b's land")
	t.check(bl.land_text(s, 0, site) == "Land of a distant nation", "land before we meet: '%s'" % bl.land_text(s, 0, site))
	# we meet: the name is back everywhere
	s.civs.life.civ[a].cause = "Thriving: full granaries, buying Grain from %s" % bn
	s.trade.meet(s, b, "explored")
	scr.open(s)
	t.check(_cards_text(scr).contains("buying Grain from %s" % bn), "after we meet the card says %s" % bn)
	t.check(_all_text(scr.deal_rows[0]).contains(bn), "and the deal row")
	t.check(CivMarks.note(s, m).contains(bn) and bl.land_text(s, 0, site) == "%s territory" % bn, "and the map: '%s'" % bl.land_text(s, 0, site))
	bl.free()
	t.root.remove_child(scr)
	scr.free()

func test_ui_words_hide_unmet_whole_names(t) -> void:
	var s = WV._game()
	var ids: Array = s.civs.civ_ids()
	var a: int = ids[0]
	var b: int = ids[1]
	s.trade.meet(s, a, "explored")
	s.civs.civs[a].name = "Norvale Reach"
	s.civs.civs[b].name = "Norvale"
	t.check(Contract.hide_unmet(s, "Norvale sells to Norvale Reach") == "A distant nation sells to Norvale Reach", "a met name that contains an unmet one stays whole")
	t.check(Contract.hide_unmet(s, "Norvales and 5 wheat") == "Norvales and 5 wheat", "part of a word is not a name")
	t.check(Contract.hide_unmet(s, "") == "" and Contract.hide_unmet(s, "Norvale Reach") == "Norvale Reach", "nothing to hide")

# --- Lane ui-left: one of a good is singular ---------------------------------------------------------------------------

func test_ui_left_one_of_a_good(t) -> void:
	var one := {"logs": "1 log", "planks": "1 plank", "parts": "1 part", "bricks": "1 brick"}
	for r in Defs.RES_COUNT:
		var nm := String(Defs.RES_NAMES[r])
		t.check(Contract.amount(1, r) == String(one.get(nm, "1 " + nm)), "one of %s: %s" % [nm, Contract.amount(1, r)])
		t.check(Contract.amount(2, r) == ("2 engines" if nm == "engine" else "2 " + nm), "two of %s: %s" % [nm, Contract.amount(2, r)])
		t.check(one.has(nm) or not nm.ends_with("s") or nm in ["glass", "electronics"], "%s is a plural with no word for one" % nm)
	t.check(Contract.cost_text({"planks": 1, "logs": 2, "bricks": 1}) == "1 plank, 2 logs, 1 brick", Contract.cost_text({"planks": 1, "logs": 2, "bricks": 1}))
	# every row of the Build dock and the picker: no "1 planks" in any price
	for e in Contract.picker_catalog():
		for part in Contract.cost_text(e.cost).split(", "):
			for nm in one:
				t.check(part != "1 " + nm, "%s: %s" % [e.id, part])

# --- Lane ui-left: one way to say a span of ticks ---------------------------------------------------------------------

func test_ui_left_game_span(t) -> void:
	var hour: int = Defs.DAY_TICKS / 24
	for w in [[1, "1 game hour"], [hour, "1 game hour"], [hour + 1, "2 game hours"], [14 * hour, "14 game hours"],
			[23 * hour + 1, "1 day"], [24 * hour, "1 day"], [25 * hour, "1 day 1 hour"], [30 * hour, "1 day 6 hours"],
			[48 * hour, "2 days"], [72 * hour, "3 days"], [0, "1 game hour"]]:
		t.check(Contract.game_span(int(w[0])) == String(w[1]), "%d ticks: '%s', want '%s'" % [w[0], Contract.game_span(int(w[0])), w[1]])

## Lane ui-left 16: the messages on screen, the helper's copy of them and the News tab never name a civ I have not met.
func scene_test_ui_words_messages_no_name_before_we_meet(t) -> void:
	var m = load("res://game/main.gd").new()
	m.show_title = false
	m.save_dir = t.tmp_dir + "uiwords_saves/"
	m.worlds_dir = t.tmp_dir + "uiwords_worlds/"
	t.root.add_child(m)
	m.quick_path = m.save_dir + "quick.json"
	var s = WV._game()
	var ids: Array = s.civs.civ_ids()
	var a: int = ids[0]
	var b: int = ids[1]
	var bn: String = s.civs.civ_name(b)
	s.trade.meet(s, a, "explored")
	m._attach(s)
	s.paused = true
	s.events.clear()
	s.event_to.clear()
	var line := "%s and %s made peace" % [s.civs.civ_name(a), bn]
	s.event(line)
	m._process(0.016)
	var shown: String = m.hud._toast_label.text
	t.check(shown.contains(s.civs.civ_name(a)) and not shown.contains(bn) and shown.to_lower().contains("a distant nation"), "the message: '%s'" % shown)
	var log_txt := str(m.helper.events.items()) if m.helper != null else ""
	t.check(m.helper == null or (log_txt.contains("made peace") and not log_txt.contains(bn)), "the helper's log: '%s'" % log_txt)
	s.trade.news.append({"tick": s.tick, "civ": a, "text": "%s sold wheat to %s" % [s.civs.civ_name(a), bn]})
	var row := String(TradeScreen.news_lines(s)[0].text)
	t.check(row.contains("sold wheat to") and not row.contains(bn), "the News tab: '%s'" % row)
	s.trade.meet(s, b, "explored")
	s.events.clear()
	s.event_to.clear()
	s.event(line)
	m._process(0.3)                    # the HUD reads the messages four times a second
	# Lane news-said: the new message waits until the first one has been read. It names the civ from the start, and it
	# is the next one up.
	var said: Array = m.hud.news_waiting() + [m.hud._toast_label.text]
	t.check(said.any(func(w): return String(w).contains("made peace") and String(w).contains(bn)), "after we meet, what is said: %s" % [said])
	m.hud.drop_toast(shown)
	m._process(0.3)
	t.check(m.hud._toast_label.text.contains(bn), "after we meet: '%s'" % m.hud._toast_label.text)
	t.check(String(TradeScreen.news_lines(s)[0].text).contains(bn), "after we meet, the News tab names it")
	m.queue_free()
