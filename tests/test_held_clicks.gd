extends RefCounted
## Lane held-clicks: a button does its work when it is let go. A list that is drawn anew between press and release frees
## the pressed button and the click does nothing. Every test here presses with a real mouse button, lets the data change
## and the window look again (twice), lets go, and wants the order sent. After that the list must show the new data.
## Red proof: ui/econ/econ_ui.gd held() answering false always turns every window test here red.

const EUI = preload("res://ui/econ/econ_ui.gd")
const Commands = preload("res://sim/commands.gd")
const Defs = preload("res://sim/defs.gd")
const UiApi = preload("res://sim/citizens/ui_api.gd")
const DC = preload("res://sim/citizens/defs_cit.gd")
const Diplo = preload("res://sim/civs/diplo.gd")
const CivWar = preload("res://sim/civs/civ_war.gd")
const DT = preload("res://sim/transport/defs_transport.gd")
const Lines = preload("res://sim/transport/lines.gd")
const FireConfirm = preload("res://ui/fire_confirm.gd")
const ArmyScreen = preload("res://ui/army_screen.gd")
const ArmyBanner = preload("res://ui/army_banner.gd")
const MarketScr = preload("res://sim/army/arms_market.gd")
const PlayersPanel = preload("res://ui/players_panel.gd")
const Notables = preload("res://ui/people_notables.gd")
const LinesPanel = preload("res://ui/transport/lines_panel.gd")
const BoardPanel = preload("res://ui/transport/board_panel.gd")
const Mailbox = preload("res://ui/letters/mailbox.gd")
const LettersView = preload("res://ui/letters/letters_view.gd")
const AS = preload("res://tests/test_army_screen.gd")
const AM = preload("res://tests/test_arms_market_ui.gd")
const BC = preload("res://tests/test_bldg_crew.gd")
const TG = preload("res://tests/test_gov_screen.gd")
const TT = preload("res://tests/test_trade_screen.gd")
const CR = preload("res://tests/test_clicks_requests.gd")
const P22 = preload("res://tests/test_playfix_1222.gd")
const TN = preload("res://tests/test_notables.gd")
const TPU = preload("res://tests/test_pacts_ui.gd")
const TPacts = preload("res://tests/test_pacts.gd")
const MU = preload("res://tests/test_mp_ui.gd")
const TDS = preload("res://tests/test_diplo_screen.gd")
const TL = preload("res://tests/test_letters.gd")
const TL2 = preload("res://tests/test_letters_ui.gd")
const TCD = preload("res://tests/test_civ_desk.gd")
const TC = preload("res://tests/test_civ_diplo.gd")
const TW = preload("res://tests/test_civ_war.gd")
const R2 = preload("res://tests/test_reach2.gd")

const SPOTS := [Vector2(2, 2), Vector2(640, 360), Vector2(640, 680), Vector2(1200, 300), Vector2(20, 400), Vector2(300, 100)]

## A screen of its own for one test, handed to the other tests' helpers as their `t`: nothing else is on it, so the mouse
## hits only what the test put there.
class Stage extends RefCounted:
	var root: SubViewport
	var tmp_dir := ""
	var _t
	func _init(t) -> void:
		_t = t
		tmp_dir = String(t.tmp_dir)
		root = SubViewport.new()
		root.size = Vector2i(1280, 720)
		root.gui_disable_input = false
		t.root.add_child(root)
	func check(ok: bool, text: String) -> void:
		_t.check(ok, text)
	func done() -> void:
		root.queue_free()

## Two buttons in a list that is drawn anew, for the helper's own test.
class Box extends VBoxContainer:
	var hits := 0
	func draw_list(n: int) -> void:
		EUI.clear(self)
		for i in n:
			var b := Button.new()
			b.pressed.connect(func(): hits += 1)
			add_child(b)

## A boarding list whose ports the test names.
class FakeBoard extends BoardPanel:
	var ports: Array = []
	func destinations() -> Array:
		return ports.duplicate()
	func board_code(_to: int) -> int:
		return Lines.R_OK

class NoteColony extends RefCounted:
	var econ = null
	var cit = null

class NoteSim extends RefCounted:
	var tick := 0
	var colony = null
	var players: Array = []

static func _mouse(vp: Viewport, at: Vector2, down: bool) -> void:
	var e := InputEventMouseButton.new()
	e.button_index = MOUSE_BUTTON_LEFT
	e.pressed = down
	e.button_mask = MOUSE_BUTTON_MASK_LEFT if down else 0
	e.position = at
	e.global_position = at
	vp.push_input(e, true)

static func _move(vp: Viewport, at: Vector2, mask := 0) -> void:
	var e := InputEventMouseMotion.new()
	e.position = at
	e.global_position = at
	e.button_mask = mask
	vp.push_input(e, true)

## Is the mouse button down on it (asked of the button itself, not of the helper under test)?
static func _is_down(b: BaseButton) -> bool:
	if not b.toggle_mode:
		return b.is_pressed()
	return b.get_draw_mode() == (BaseButton.DRAW_NORMAL if b.button_pressed else BaseButton.DRAW_PRESSED)

## Press and keep holding. All tests share one frame, so no container has placed anything yet: the button is lifted out of
## its row to a free spot, and the layers that are not its own are out of the way until the release.
static func _down(t, b, what: String) -> Dictionary:
	var fit: bool = b != null and not b.disabled and b.is_visible_in_tree()
	t.check(fit, "%s: there is a button to press (%s)" % [what, "missing" if b == null else "shown %s greyed %s" % [b.is_visible_in_tree(), b.disabled]])
	if not fit:
		return {}
	var vp: Viewport = b.get_viewport()
	var away: Array = []
	for l in vp.find_children("*", "CanvasLayer", true, false):
		if l.visible and not l.is_ancestor_of(b):
			l.visible = false
			away.append(l)
	b.top_level = true
	b.size = Vector2(60, 20)
	for spot: Vector2 in SPOTS:
		b.global_position = spot
		var at: Vector2 = b.get_global_transform_with_canvas() * Vector2(8, 8)
		_move(vp, at)
		_mouse(vp, at, true)
		if _is_down(b):
			return {"vp": vp, "at": at, "away": away}
		_mouse(vp, at, false)
	t.check(false, "%s: the mouse reaches the button" % what)
	return {"vp": vp, "at": Vector2.ZERO, "away": away}

static func _up(h: Dictionary) -> void:
	if h.is_empty():
		return
	_mouse(h.vp, h.at, false)
	for l in h.away:
		if is_instance_valid(l):
			l.visible = true

## Press, the data changes, the window looks twice, let go.
static func _across(t, b, what: String, change: Callable, look: Callable) -> void:
	var h := _down(t, b, what)
	change.call()
	look.call()
	look.call()
	_up(h)

## The one order that went out, with these words in it.
static func _ordered(t, sent: Array, want: Dictionary, what: String) -> void:
	var ok := sent.size() == 1
	if ok:
		for k in want:
			ok = ok and str(sent[0].get(k, "")) == str(want[k])
	t.check(ok, "%s: the click goes out, for what was pressed: %s in %s" % [what, str(want), str(sent).left(300)])

static func _says(root: Node, text: String) -> bool:
	for l in root.find_children("*", "Label", true, false) + root.find_children("*", "Button", true, false):
		if String(l.text).contains(text):
			return true
	return false

# --- The helper ---------------------------------------------------------------------------------------------------

func scene_test_helper_knows_a_held_button(t) -> void:
	var st := Stage.new(t)
	var box := Box.new()
	st.root.add_child(box)
	box.draw_list(2)
	t.check(not EUI.held(box), "nothing held")
	var b: Button = box.get_child(0)
	var h := _down(t, b, "plain")
	t.check(EUI.held(box), "a pressed button is held")
	_up(h)
	t.check(not EUI.held(box) and box.hits == 1, "let go: not held, one click")
	for on in [false, true]:                          # a toggle, off and on
		b = box.get_child(1)
		b.toggle_mode = true
		b.set_pressed_no_signal(on)
		_move(st.root, Vector2(1279, 719))
		t.check(not EUI.held(box), "a toggle that is %s is not held by itself" % on)
		h = _down(t, b, "toggle")
		t.check(EUI.held(box), "a pressed toggle that is %s is held" % on)
		_up(h)
		t.check(not EUI.held(box) and b.button_pressed != on, "the toggle turned and is free")
	st.done()

func scene_test_helper_lets_go_every_way(t) -> void:
	var st := Stage.new(t)
	var box := Box.new()
	st.root.add_child(box)
	box.draw_list(1)
	var h := _down(t, box.get_child(0), "dragged out")
	_move(st.root, Vector2(1279, 719), MOUSE_BUTTON_MASK_LEFT)
	h.at = Vector2(1279, 719)
	_up(h)
	t.check(not EUI.held(box) and box.hits == 0, "let go outside: no click, nothing stays held")
	h = _down(t, box.get_child(0), "hidden")
	(box.get_child(0) as Button).visible = false
	t.check(not EUI.held(box), "a hidden button holds nothing back")
	_nothing_more(t, box, h, "hidden")
	box.draw_list(1)
	h = _down(t, box.get_child(0), "greyed")
	(box.get_child(0) as Button).disabled = true
	t.check(not EUI.held(box) and box.hits == 0, "a greyed button holds nothing back and was no click")
	_nothing_more(t, box, h, "greyed")
	box.draw_list(1)
	h = _down(t, box.get_child(0), "window closed")
	box.visible = false
	t.check(not EUI.held(box), "a closed window holds nothing back")
	_nothing_more(t, box, h, "window closed")
	box.visible = true
	h = _down(t, box.get_child(0), "window taken away")
	st.root.remove_child(box)
	t.check(not EUI.held(box) and box.hits == 0, "a window that left holds nothing back and was no click")
	_nothing_more(t, box, h, "window taken away")
	box.queue_free()
	st.done()

## Letting go afterwards does nothing. The engine lets go of a button by itself in the moment it is hidden, and that is a
## click on that same button (Godot's Viewport, not ours): counted here, at most one, and none at the real release.
static func _nothing_more(t, box: Box, h: Dictionary, what: String) -> void:
	var by_hiding := box.hits
	print("SAY held %s: %d click(s) before the release" % [what, by_hiding])
	_up(h)
	t.check(by_hiding <= 1 and box.hits == by_hiding, "%s: the release itself does nothing (%d, was %d)" % [what, box.hits, by_hiding])
	box.hits = 0

# --- Army -----------------------------------------------------------------------------------------------------------

func scene_test_army_recruit(t) -> void:
	var st := Stage.new(t)
	var r: Array = AS._with_barracks(AS.SEED)
	var s = r[0]
	var sent: Array = []
	var scr = AS.new()._screen(st, s)
	scr.command.connect(func(c): sent.append(c))
	var b = AS._find(scr, "Recruit")
	var old: int = b.get_instance_id() if b != null else 0
	_across(t, b, "army", func(): s.colony.add_colonists(1), func(): scr._process(1.0))
	_ordered(t, sent, {"type": "recruit", "barracks": r[1]}, "army")
	scr._process(1.0)
	b = AS._find(scr, "Recruit")
	t.check(b != null and b.get_instance_id() != old, "army: after letting go the page is drawn with the new count")
	st.done()

func scene_test_arms_market_accept(t) -> void:
	var st := Stage.new(t)
	var r: Array = AS._with_barracks(AM.SEED)
	var s = r[0]
	var ids: Dictionary = AM.seed_market(s.colony)
	t.check(not ids.is_empty(), "arms: the market has offers")
	s.colony.tech.unlock_all(true)
	var sent: Array = []
	var scr = AS.new()._screen(st, s)
	scr.command.connect(func(c): sent.append(c))
	scr.show_tab(ArmyScreen.T_ARMS)
	var p = scr.market
	var m = s.colony.arms_market
	_across(t, p.find_child("Accept_1", true, false), "arms", func(): m.of = m.of.slice(0, MarketScr.OC), func(): scr._process(1.0))
	_ordered(t, sent, {"type": "arms_offer", "id": 1, "op": "accept"}, "arms")
	scr._process(1.0)
	t.check(p.find_child("Offer_2", true, false) == null, "arms: after letting go the gone offer is off the list")
	st.done()

func scene_test_army_banner_show(t) -> void:
	var st := Stage.new(t)
	var w: Array = TW._world(st)
	var s = w[0]
	if s == null:
		t.check(false, "banner: a world with a civ in reach")
		return
	TW._anger(s, w[1])
	t.check(TW._go(st, s, s.tick + 12 * TW.DAY, w[1], CivWar.St.HERE), "banner: an army is on the way")
	var box = ArmyBanner.new()
	st.root.add_child(box)
	box.hud = null
	box.sim_fn = func(): return s
	box.me_fn = func(): return 0
	var shown: Array = []
	box.show_army.connect(func(x, y): shown.append([x, y]))
	box._process(1.0)
	box.visible = true                       # ui/hud.gd place_banner does that in the game
	var n: int = box._said.size()
	t.check(n >= 1, "banner: it speaks")
	if n >= 1:
		var fake = box._said[0]
		box._said.append(fake.duplicate() if fake is Array or fake is Dictionary else fake)   # one army more than there is now
		_across(t, box.find_child("Show", true, false), "banner", func(): pass, func(): box._process(1.0))
		t.check(shown.size() == 1, "banner: Show moves the view: %s" % str(shown))
		box._process(1.0)
		t.check(box._said.size() == n, "banner: after letting go it says what is so now")
	st.done()

# --- Works crew card, requests ----------------------------------------------------------------------------------------

func scene_test_building_crew_move(t) -> void:
	var st := Stage.new(t)
	var bc = BC.new()
	var m = bc._new_main(st, true)
	m.sim.colony.cit.gov.crew_slots = 0
	bc._steps(m, 3)
	m.cit_ui.sync()
	var h = m.hud_colony
	var farm: int = bc._building(m, "farm")
	var crew: Array = bc._crew(m, 2)
	t.check(farm > 0 and crew.size() == 2, "crew card: a farm and two people")
	for a in crew:
		bc._post(m, a, farm)
	bc._steps(m, 2)
	m.select_building(farm)
	var s = m.sim
	var look := func(): h.crew.show_building(s, s.colony.building(farm))
	look.call()
	t.check(h.crew.rows.size() == 2, "crew card: both are on it (%d)" % h.crew.rows.size())
	var gone := func():
		s.colony.cit.set_job(crew[1], DC.Job.NONE, 0)
	_across(t, h.panel.find_child("CrewAtMove_%d" % crew[0], true, false), "crew card", gone, look)
	t.check(m.cit_ui.gov.picker_open() and int(m.cit_ui.gov.picker_aid) == int(crew[0]), "crew card: Move opens the picker for the pressed person")
	look.call()
	t.check(not h.crew.rows.has(crew[1]), "crew card: after letting go the one who left is off it")
	m.free()
	st.done()

func scene_test_world_request_allow(t) -> void:
	var a := {"id": "a", "pid": 1, "cmd": {"type": "cheat", "name": "give", "args": ["logs", 50.0]}}
	var b := {"id": "b", "pid": 1, "cmd": {"type": "cheat", "name": "give", "args": ["logs", 60.0]}}
	var c: Array = CR.new()._card(t, [a])
	var w = c[1]
	var net = c[2]
	_across(t, w.list.get_child(0).get_child(1), "request", func(): net.asks = [a, b], func(): w.refresh())
	t.check(net.said.size() == 1 and String(net.said[0][0]) == "grant" and str(net.said[0][1]).contains("50"), "request: Allow goes out for the pressed one: %s" % str(net.said))
	net.asks = [b]
	w.refresh()
	t.check(w.list.get_child_count() == 1 and w.visible, "request: after letting go the new one is there")
	c[0].queue_free()

# --- Government ----------------------------------------------------------------------------------------------------------

func scene_test_gov_crew_page(t) -> void:
	var st := Stage.new(t)
	var tg = TG.new()
	var m = tg._new_main(st, true)
	m.sim.colony.cit.gov.crew_slots = 0
	tg._steps(m, 3)
	m.cit_ui.sync()
	var s = m.sim
	var g = m.cit_ui.gov
	var farm: int = tg._public_building(m, "farm")
	var crew: Array = BC.new()._crew(m, 2)
	tg._tap(m, KEY_6)
	g.show_tab("crew")
	g.refresh()
	var look := func(): g._process(1.0)
	# who works where
	_across(t, g.root.find_child("CrewMove_%d" % crew[0], true, false), "roster", func(): s.colony.cit.set_job(crew[1], DC.Job.NONE, 0), look)
	t.check(g.picker_open() and int(g.picker_aid) == int(crew[0]), "roster: Move opens the picker for the pressed person")
	look.call()
	t.check(g.root.find_child("CrewRow_%d" % crew[1], true, false) == null, "roster: after letting go the one who left is off it")
	# the Move picker
	var made: Array = [0]
	var n: int = g.sent.size()
	_across(t, g.root.find_child("PickB_%d" % farm, true, false), "picker", func(): made[0] = tg._public_building(m, "farm"), look)
	t.check(made[0] > 0, "picker: a second farm stands")
	_ordered(t, g.sent.slice(n), {"type": "cit_post", "aid": crew[0], "bid": farm}, "picker")
	var mv = g.root.find_child("CrewMove_%d" % crew[0], true, false)
	if mv != null:
		mv.pressed.emit()
		look.call()
	t.check(g.root.find_child("PickB_%d" % made[0], true, false) != null, "picker: opened again it has the new farm")
	# staff of the public buildings
	n = g.sent.size()
	var b = g.root.find_child("PubUp_%d" % farm, true, false)
	if b == null or b.disabled:
		b = g.root.find_child("PubFire_%d" % farm, true, false)
	_across(t, b, "staff", func(): made[0] = tg._public_building(m, "farm"), look)
	t.check(made[0] > 0, "staff: a third farm stands")
	t.check(g.sent.size() == n + 1 or (is_instance_valid(b) and FireConfirm.armed(b)), "staff: the press counts (%s): %s" % [b.name if is_instance_valid(b) else &"gone", str(g.sent.slice(n))])
	look.call()
	t.check(g.pub_rows.has(made[0]), "staff: after letting go the new farm has a row")
	g.close()
	m.free()
	st.done()

func scene_test_gov_other_pages(t) -> void:
	var st := Stage.new(t)
	var tg = TG.new()
	var m = tg._new_main(st, true)
	tg._steps(m, 3)
	m.cit_ui.sync()
	var s = m.sim
	var g = m.cit_ui.gov
	var farm: int = tg._public_building(m, "farm")
	s.colony.tech.unlock("work_orders")
	tg._tap(m, KEY_6)
	var look := func(): g._process(1.0)
	# priorities
	g.show_tab("priorities")
	g.refresh()
	var made: Array = [0]
	var n: int = g.sent.size()
	var b = null
	for x in g.prio_box.find_children("*", "Button", true, false):
		if b == null and not x.button_pressed:
			b = x
	_across(t, b, "priorities", func(): made[0] = tg._public_building(m, "farm"), look)
	t.check(farm > 0 and made[0] > 0, "priorities: two farms stand")
	_ordered(t, g.sent.slice(n), {"type": "set_priority", "id": farm}, "priorities")
	look.call()
	t.check(g.prio_box.find_children("*", "Button", true, false).size() == 6, "priorities: after letting go both farms are listed")
	# petitions
	var fam: Array = Array(UiApi.family_ids(s))
	t.check(fam.size() >= 2, "petitions: two families")
	if fam.size() >= 2:
		var hh = s.colony.cit.hh
		for f in [fam[0], fam[1]]:
			hh.petition[f] = "a depot for their goods"
		g.show_tab("petitions")
		g.refresh()
		n = g.sent.size()
		_across(t, g.root.find_child("PetGrant_%d" % fam[0], true, false), "petitions", func(): hh.petition[fam[1]] = "", look)
		_ordered(t, g.sent.slice(n), {"type": "cit_petition", "hid": fam[0], "answer": "grant"}, "petitions")
		look.call()
		t.check(g.root.find_child("PetGrant_%d" % fam[1], true, false) == null, "petitions: after letting go the other one is gone")
	# bounties
	var post := func(res: int):
		s.enqueue({"type": "cit_bounty", "tick": s.tick, "op": "post", "res": res, "units": 50, "reward": 3})
		tg._steps(m, 2)
	post.call(Defs.Res.LOGS)
	g.show_tab("bounties")
	g.refresh()
	var rows: Array = UiApi.bounty_rows(s)
	t.check(rows.size() == 1, "bounties: one is posted (%d)" % rows.size())
	if rows.size() == 1:
		var id := int(rows[0].id)
		n = g.sent.size()
		_across(t, g.root.find_child("BountyCancel_%d" % id, true, false), "bounties", func(): post.call(Defs.Res.STONE), look)
		_ordered(t, g.sent.slice(n), {"type": "cit_bounty", "op": "cancel", "id": id}, "bounties")
		look.call()
		var now: Array = UiApi.bounty_rows(s)
		t.check(now.size() == 2 and g.root.find_child("Bounty_%d" % int(now[1].id), true, false) != null, "bounties: after letting go the new one is listed")
	g.close()
	m.free()
	st.done()

# --- Trade, goals, people --------------------------------------------------------------------------------------------------

func scene_test_trade_agreements(t) -> void:
	var st := Stage.new(t)
	var s = TT._game()
	var ids: Array = TT._by_dist(s)
	t.check(ids.size() >= 2, "trade: two civs")
	if ids.size() < 2:
		return
	s.trade.meet(s, ids[0], "test")
	var scr = TT.new()._screen(st, s)
	scr.open()
	scr.refresh(s)
	var got: Array = []
	scr.agreements.connect(func(c): got.append(int(c)))
	var card = scr.find_child("Civ_%d" % ids[0], true, false)
	t.check(card != null, "trade: the civ has a card")
	if card != null:
		_across(t, card.find_child("Agreements", true, false), "trade", func(): s.trade.meet(s, ids[1], "test"), func(): scr.refresh(s))
		t.check(got == [int(ids[0])], "trade: Agreements opens for the pressed civ: %s" % str(got))
		scr.refresh(s)
		t.check(scr.find_child("Civ_%d" % ids[1], true, false) != null, "trade: after letting go the new civ has a card")
	st.done()

func scene_test_goal_choose(t) -> void:
	var st := Stage.new(t)
	var p22 = P22.new()
	var keep: int = p22.GameTheme.ui_scale
	var m = p22._main_at(st, Vector2i(1280, 720))
	m.sim.day = 1
	var g = p22._goals(m)
	P22._again(g)
	var goals = m.sim.players[0].goals
	t.check(g.shown == "strip" and g.offered.size() >= 2, "goals: a choice is offered (%s %s)" % [g.shown, str(g.offered)])
	if g.shown == "strip" and g.offered.size() >= 2:
		var id := String(g.offered[0])
		var other := String(g.offered[1])
		var b = null
		for x in g.col.find_child("Card_" + id, true, false).find_children("*", "Button", true, false):
			if String(x.text) == "Choose":
				b = x
		_across(t, b, "goals", func(): goals.done.append(other), func(): g.refresh())
		m.sim.step()
		t.check(String(goals.active) == id, "goals: the pressed goal is chosen (%s, wanted %s)" % [goals.active, id])
		g.refresh()
		t.check(g.shown == "check" and g.col.find_child("Card_" + other, true, false) == null, "goals: after letting go its steps show (%s)" % g.shown)
	p22._drop(m, keep)
	st.done()

func scene_test_people_family_row(t) -> void:
	var st := Stage.new(t)
	var tg = TG.new()
	var m = tg._new_main(st, true)
	tg._steps(m, 3)
	m.cit_ui.sync()
	tg._tap(m, KEY_4)
	var p = m.cit_ui.people
	p.refresh()
	var ids: Array = p.rows.keys().filter(func(h): return h != p.selected)
	t.check(ids.size() >= 2, "people: two families that are not open (%d)" % ids.size())
	if ids.size() >= 2:
		var hh = m.sim.colony.cit.hh
		var old: int = p.rows[ids[1]].get_instance_id()
		_across(t, p.rows[ids[0]], "people", func(): hh.crest[ids[1]] = (int(hh.crest[ids[1]]) + 1) % 4, func(): p.refresh())
		t.check(p.selected == ids[0], "people: the pressed family opens (%s, wanted %s)" % [p.selected, ids[0]])
		p.refresh()
		t.check(p.rows[ids[1]].get_instance_id() != old, "people: after letting go the list is drawn anew")
	m.free()
	st.done()

func scene_test_notables_row(t) -> void:
	var st := Stage.new(t)
	var w: Dictionary = TN._made(20)
	TN._firms(w, 12)                          # under ten companies nobody runs a big one
	TN._day(w)
	var s := NoteSim.new()
	s.colony = NoteColony.new()
	s.colony.econ = w.e
	s.colony.cit = w.c.cit
	s.players = [s]
	var left := VBoxContainer.new()
	var right := VBoxContainer.new()
	st.root.add_child(left)
	st.root.add_child(right)
	var n = Notables.new()
	n.build(left, right, Vector2(150, 100))
	n.show(true)
	n.refresh(s)
	var ids: Array = n.rows.keys().filter(func(i): return i != n.selected)
	t.check(ids.size() >= 1, "notables: rows (%d)" % n.rows.size())
	if ids.size() >= 1:
		var had: int = n.rows.size()
		var more := func(): w.e.notables.recognise(1, TN.N.Ev.HERO)      # someone of the poorest family
		_across(t, n.rows[ids[0]], "notables", more, func(): n.refresh(s))
		t.check(n.selected == ids[0], "notables: the pressed person opens (%s, wanted %s)" % [n.selected, ids[0]])
		n.refresh(s)
		t.check(n.rows.size() > had, "notables: after letting go the new one is listed (%d, was %d)" % [n.rows.size(), had])
	st.done()

# --- Players and diplomacy ----------------------------------------------------------------------------------------------------

func scene_test_players_panel(t) -> void:
	var st := Stage.new(t)
	var w: Array = TPU._world(st)
	t.check(not w.is_empty(), "players: a world of two")
	if w.is_empty():
		return
	var s = w[0]
	TPacts._open(s)
	var sess = TPU._session(s, 0)
	var p = PlayersPanel.new()
	st.root.add_child(p)
	p.open(sess)
	var sent: Array = []
	s.net_out = func(c): sent.append(c)
	# someone joins, leaves or is renamed: the whole list is drawn anew
	var was: String = sess.list[1].name
	var rename := func():
		sess.list[1].name = "Zedekiah"
		sess.emit_signal("roster_changed")
	_across(t, p.buttons.get("pact_offer_1_1"), "players", rename, func(): p._process(1.0))
	_ordered(t, sent, {"type": "pact", "to": 1, "op": "offer", "kind": "peace"}, "players")
	p._process(1.0)
	t.check(_says(p, "Zedekiah"), "players: after letting go the list has the new name")
	sess.list[1].name = was
	p.open(sess)
	# their offer comes in while mine is being pressed: the row's buttons change
	sent.clear()
	var theirs := func():
		s.net_out = null
		TPacts._pact(s, 1, 0, "offer", "peace")
		s._rel_sync()
		s.net_out = func(c): sent.append(c)
	_across(t, p.buttons.get("pact_offer_1_1"), "pact row", theirs, func(): p.refresh_pacts())
	_ordered(t, sent, {"type": "pact", "to": 1, "op": "offer", "kind": "peace"}, "pact row")
	p.refresh_pacts()
	t.check(p.buttons.has("pact_accept_1"), "pact row: after letting go their offer has its answer buttons")
	s.net_out = null
	p.queue_free()
	MU._done()
	st.done()

func scene_test_diplomacy_players(t) -> void:
	var st := Stage.new(t)
	var r: Array = TDS._setup(st, 751)
	t.check(not r.is_empty(), "diplomacy: a world of two")
	if r.is_empty():
		return
	var s = r[0]
	var a = r[1]
	TL._war(s, Defs.Difficulty.HARD)
	a.ui.open_deals(1)
	a.tick()
	var look := func(): a.desk._process(0.6)
	# the rows
	var row = a.desk.rows.get(1)
	var hits: Array = []
	if row != null:
		row.pressed.connect(func(): hits.append(1))
	_across(t, row, "diplomacy row", func(): a.session.list[1].online = false, look)
	t.check(hits.size() == 1, "diplomacy row: the click arrives")
	look.call()
	t.check(a.desk.rows.get(1) != null and (not is_instance_valid(row) or a.desk.rows[1] != row), "diplomacy row: after letting go it is drawn anew")
	# the pact buttons over the talk
	var n: int = a.host.sent.size()
	_across(t, a.desk.find_child("Pact_offer_1", true, false), "diplomacy pact", func(): a.session.list[1].online = true, look)
	var went: Array = a.host.sent.slice(n).filter(func(c): return String(c.type) == "pact")
	_ordered(t, went, {"type": "pact", "to": 1, "op": "offer", "kind": "peace"}, "diplomacy pact")
	look.call()
	t.check(a.desk.find_child("Pact_withdraw_1", true, false) != null, "diplomacy pact: after letting go it can be taken back")
	TDS._end(r)
	st.done()

func scene_test_diplomacy_civs(t) -> void:
	var st := Stage.new(t)
	var s = TC._world()
	var c = TCD._solo(st, s)
	TCD._meet(s, 0)
	c.tick()
	var cid: int = TC._easy(s)
	var rest: Array = s.civs.civ_ids().filter(func(x): return x != cid)
	TCD._calm(s, c, cid)
	TCD._show(st, c, cid)
	# the rows
	var row = c.desk.civs.rows.get(rest[0])
	var moved := func():
		TC._at(s, rest[1], -60, 0)
		s.diplo._after(s, s.tick)
	_across(t, row, "civ row", moved, func(): c.tick())
	t.check(int(c.desk.civs.cid) == int(rest[0]), "civ row: the pressed civ opens (%s, wanted %s)" % [c.desk.civs.cid, rest[0]])
	c.tick()
	t.check(c.desk.civs.rows.get(rest[0]) != null and (not is_instance_valid(row) or c.desk.civs.rows[rest[0]] != row), "civ row: after letting go it is drawn anew")
	# the papers
	TCD._calm(s, c, cid)
	TCD._show(st, c, cid)
	var d: Dictionary = TCD._theirs(s, c, cid, Diplo.MAP, rest[0])
	var d2: Array = [{}]
	_across(t, c.find("DeclineCiv", c.card(d.id)), "civ paper", func(): d2[0] = TCD._theirs(s, c, cid, Diplo.TRIBUTE, rest[0]), func(): c.tick())
	t.check(String(d.state) == "declined", "civ paper: Decline reaches the pressed paper (%s)" % d.state)
	t.check(String(d2[0].state) == "offered", "civ paper: the new paper is untouched (%s)" % d2[0].state)
	c.tick()
	t.check(c.card(d2[0].id) != null, "civ paper: after letting go the new one is listed")
	c.host.queue_free()
	st.done()

func scene_test_mailbox_reply(t) -> void:
	TL2._done()
	var st := Stage.new(t)
	var s = TL2._sim()
	var lt = TL2.Letters.new()
	LettersView.stand_in = lt
	TL2._letter(lt, 1, 1, 0, "first", 100)
	var mb = Mailbox.new()
	st.root.add_child(mb)
	mb.open(s, 0, LettersView.roster_map(TL2._session().list), func(_c): pass)
	var to: Array = []
	mb.reply.connect(func(pid): to.append(int(pid)))
	var card = mb.list.find_child("Letter_1", true, false)
	t.check(card != null, "mailbox: the letter has a card")
	if card != null:
		var b = card.find_child("Reply", true, false)
		var more := func(): TL2._letter(lt, 2, 2, 0, "second", 200)
		_across(t, b, "mailbox", more, func(): mb.changed())
		t.check(to == [1], "mailbox: Reply opens for the sender of the pressed letter: %s" % str(to))
		mb._process(0.1)
		t.check(mb.list.find_child("Letter_2", true, false) != null, "mailbox: after letting go the new letter is there")
	TL2._done()
	st.done()

# --- Boats and trains -----------------------------------------------------------------------------------------------------------

func scene_test_lines_delete(t) -> void:
	var st := Stage.new(t)
	var w: Array = R2._with_line(st, DT.P_DOCK, DT.V_BARGE)
	var s = w[0]
	var first: Dictionary = s.transport.lines_of(0)[0]
	R2._stock(s, DT.V_BARGE, 1)
	var rc: int = s.transport.apply_line(s, 0, {"a": first.b, "b": first.a, "v": DT.V_BARGE, "res": [], "dir": 0, "n": 1,
		"pts": [[R2.B.x, R2.B.y], [R2.A.x, R2.A.y]]})
	var ls: Array = s.transport.lines_of(0)
	t.check(rc == Lines.R_OK and ls.size() == 2, "lines: a second line opens (%s)" % Lines.reason_text(rc, DT.V_BARGE))
	if ls.size() == 2:
		var gone := int(ls[0].id)
		var mine := int(ls[1].id)
		var p = LinesPanel.new()
		st.root.add_child(p)
		p.open(s)
		var sent: Array = []
		p.command.connect(func(c): sent.append(c))
		var drop := func():
			s.transport.lines.erase(gone)
			s.transport.version += 1
		_across(t, p.list_box.get_node_or_null("Line_%d/Buttons/Delete" % mine), "lines", drop, func(): p._refresh_list())
		_ordered(t, sent, {"type": "line_del", "line": mine}, "lines")
		p._refresh_list()
		t.check(p.list_box.get_node_or_null("Line_%d" % gone) == null and p.list_box.get_node_or_null("Line_%d" % mine) != null, "lines: after letting go the gone line is off the list")
	st.done()

func scene_test_board_list(t) -> void:
	var st := Stage.new(t)
	var w: Array = R2._with_line(st, DT.P_DOCK, DT.V_BARGE)
	var s = w[0]
	var l: Dictionary = s.transport.lines_of(0)[0]
	var p := FakeBoard.new()
	p.ports = [int(l.a), int(l.b)]
	st.root.add_child(p)
	p.open(s, 99)
	var sent: Array = []
	p.command.connect(func(c): sent.append(c))
	_across(t, p.list_box.get_node_or_null("Board_%d" % int(l.b)), "board", func(): p.ports = [int(l.b)], func(): p.refresh())
	_ordered(t, sent, {"type": "board", "to": int(l.b)}, "board")
	p.refresh()
	t.check(p.list_box.get_child_count() == 1, "board: after letting go one port is left")
	st.done()
