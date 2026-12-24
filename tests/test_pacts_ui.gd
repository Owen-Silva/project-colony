extends RefCounted
## Pacts on screen (lane pacts): the players list (ui/players_panel.gd) of two players over one real Sim. Every step
## presses the REAL buttons (they must be there, visible and enabled, and read what the step says) and then compares
## both lists with the sim: state, offers, countdown. Then the map overlay and the air panel: an attack on a partner is
## refused with the sim's own words and nothing is sent.

const Commands = preload("res://sim/commands.gd")
const CA = preload("res://sim/army/commands_army.gd")
const AD = preload("res://sim/army/army_defs.gd")
const Defs = preload("res://sim/defs.gd")
const Rel = preload("res://sim/army/relations.gd")
const Sim = preload("res://sim/sim.gd")
const PlayersPanel = preload("res://ui/players_panel.gd")
const Overlay = preload("res://ui/map_overlays.gd")
const SquadChips = preload("res://ui/squad_chips.gd")
const TP = preload("res://tests/test_pacts.gd")
const OD = preload("res://tests/test_orbit_drops.gd")
const MU = preload("res://tests/test_mp_ui.gd")
const MO = preload("res://tests/test_map_overlays.gd")
const TA = preload("res://tests/test_air.gd")
const AU = preload("res://tests/test_air_ui.gd")
const WB = preload("res://tests/test_army_wire_b.gd")
const WT = preload("res://tests/test_army_wire_theft.gd")
const PE = preload("res://tests/test_polish_1210e.gd")
const GameTheme = preload("res://ui/game_theme.gd")
const Contract = preload("res://ui/contract.gd")

class Ls extends RefCounted:
	var sim = null

class PactSession extends MU.FakeSession:
	var ls = null

class Hud extends RefCounted:
	var said: Array = []
	func toast(m: String) -> void:
		said.append(m)

class HudMain extends MO.StubMain:
	var hud = null

## Three colonies: Alex (0), Sam (1) and Alexandrina (2).
static func _world(t) -> Array:
	var w := WB._duo(t, WB.SEED_B)
	if w.is_empty():
		return []
	var s = w[0]
	s.players[0].name = "Alex"
	var h: Vector2i = s.players[0].colony.home
	if s.add_player("Alexandrina", "Tidewater", 2) == null:
		s.add_player("Alexandrina", "Tidewater", 2, s.find_landing(posmod(h.x + 800, Defs.WORLD_W), h.y))
	t.check(s.players.size() == 3, "three colonies")
	return [s] if s.players.size() == 3 else []

static func _session(s, me: int) -> PactSession:
	var f := PactSession.new()
	f.role = "host" if me == 0 else "client"
	f.my_pid = me
	f.ls = Ls.new()
	f.ls.sim = s
	for p in s.players:
		f.list.append(MU._p(p.pid, String(p.name), "", true, p.pid == me, p.pid == 0))
	return f

static func _line(p, pid: int) -> String:
	var l = p.list_box.get_node_or_null("Line_%d/Pact" % pid)
	return String(l.text) if l != null and l.is_visible_in_tree() else ""

## The words on the buttons of one row, left to right.
static func _btns(p, pid: int) -> Array:
	var out: Array = []
	var bx = p.list_box.get_node_or_null("Line_%d/PactButtons" % pid)
	if bx != null and bx.is_visible_in_tree():
		for b in bx.get_children():
			out.append(String(b.text))
	return out

## Presses a button as a player can: it must exist, show, be enabled and read `words`. The command goes out stamped
## with that player (the lockstep does this from the slot), runs, and both lists look again.
static func _press(t, s, ps: Array, me: int, key: String, words: String) -> void:
	var b = ps[me].buttons.get(key)
	t.check(b != null, "player %d has the button %s" % [me, key])
	if b == null:
		return
	t.check(b.is_visible_in_tree() and not b.disabled and b.text == words, "%s: '%s' visible=%s disabled=%s" % [key, b.text, b.is_visible_in_tree(), b.disabled])
	s.net_out = func(c: Dictionary) -> void:
		var cc := c.duplicate(true)
		cc["by"] = me
		s.enqueue_net(cc)
	b.pressed.emit()
	s.net_out = null
	s.apply_due()
	s._rel_sync()
	_look(ps)

static func _look(ps: Array) -> void:
	for p in ps:
		p.refresh_pacts()

## What a list must say, worked out from the sim's own queries (not from pact_view).
static func _want(s, me: int, pid: int) -> String:
	var r = s.relations
	var k: int = r.pact_of(me, pid)
	var out := "At war"
	if k == 0 and (s.tick < r.cols[me * Rel.K_N + Rel.K_PROT_UNTIL] or s.tick < r.cols[pid * Rel.K_N + Rel.K_PROT_UNTIL]):
		out = "Protected"
	elif k > 0:
		out = ["Peace", "Allies"][k - 1]
		var left: int = r.pact_left(me, pid, s.tick)
		if left > 0:
			var hr := ceili(left / 750.0)      # 18000 ticks = 24 game hours
			var span := "%d game hour%s" % [hr, "" if hr == 1 else "s"]
			if hr >= 24:
				span = "%d day%s" % [hr / 24, "" if hr < 48 else "s"]
				if hr % 24 != 0:
					span += " %d hour%s" % [hr % 24, "" if hr % 24 == 1 else "s"]
			out = "%s ends in %s" % [["Peace", "Alliance"][k - 1], span]
	if r.offer_of(pid, me) > 0:
		out += ", offers " + ["peace", "an alliance"][r.offer_of(pid, me) - 1]
	elif r.offer_of(me, pid) > 0:
		out += ", you offered " + ["peace", "an alliance"][r.offer_of(me, pid) - 1]
	return out

static func _same(t, s, ps: Array, a: String, ab: Array, b: String, bb: Array, what: String) -> void:
	t.check(_line(ps[0], 1) == a and _want(s, 0, 1) == a, "%s: Alex reads '%s', the sim says '%s'" % [what, _line(ps[0], 1), _want(s, 0, 1)])
	t.check(_line(ps[1], 0) == b and _want(s, 1, 0) == b, "%s: Sam reads '%s', the sim says '%s'" % [what, _line(ps[1], 0), _want(s, 1, 0)])
	t.check(_btns(ps[0], 1) == ab, "%s: Alex's buttons %s" % [what, _btns(ps[0], 1)])
	t.check(_btns(ps[1], 0) == bb, "%s: Sam's buttons %s" % [what, _btns(ps[1], 0)])
	for me in 2:
		t.check(_line(ps[me], me) == "" and _btns(ps[me], me).is_empty(), "%s: nothing on my own row" % what)
		t.check(_line(ps[me], 2) == _want(s, me, 2), "%s: the third row stays as the sim has it" % what)

## A player who has only soldiers from orbit here: nothing on either list before they land, then peace is offered,
## accepted and ended with the same buttons as between two towns.
func scene_test_pacts_ui_soldiers_only(t) -> void:
	for first: int in [0, 1]:
		var w: Array = OD._guest()
		var s = w[0]
		OD._open(s, [0])
		var ps: Array = []
		for me in 2:
			var p = PlayersPanel.new()
			t.root.add_child(p)
			p.open(_session(s, me))
			ps.append(p)
		for me in 2:
			t.check(_line(ps[me], 1 - me) == "" and _btns(ps[me], 1 - me).is_empty(), "nobody is down: nothing to agree on %d's list" % me)
		t.check(OD.Drops.land(s, 1, 0, [OD._made(4)], OD.NC._land(s, w[1], 60)) == "", "they land")
		_look(ps)
		var offers := ["Offer peace", "Offer alliance"]
		for me in 2:
			t.check(_line(ps[me], 1 - me) == "At war" and _btns(ps[me], 1 - me) == offers, "%d's list: '%s' %s" % [me, _line(ps[me], 1 - me), _btns(ps[me], 1 - me)])
		var second := 1 - first
		_press(t, s, ps, first, "pact_offer_1_%d" % second, "Offer peace")
		t.check(_line(ps[second], first) == "At war, offers peace", _line(ps[second], first))
		_press(t, s, ps, second, "pact_accept_%d" % first, "Accept")
		t.check(s.relations.pact_of(0, 1) == Rel.PACT_PEACE and _line(ps[0], 1) == "Peace" and _line(ps[1], 0) == "Peace", "%d first: peace in the sim and on both lists" % first)
		_press(t, s, ps, 1, "pact_break_0", "Break")
		_press(t, s, ps, 1, "pact_break_0", "Break it?")
		t.check(s.relations.pact_left(0, 1, s.tick) > 0, "and he ends it")
		for p in ps:
			p.close()
			p.queue_free()

func scene_test_pacts_ui_press_every_button(t) -> void:
	var w := _world(t)
	if w.is_empty():
		return
	var s = w[0]
	s.step()
	var ps: Array = []
	for me in 2:
		var p = PlayersPanel.new()
		t.root.add_child(p)
		p.open(_session(s, me))
		ps.append(p)
	var offers := ["Offer peace", "Offer alliance"]
	var ally := ["Offer alliance"]      # nobody can be attacked yet: no peace to offer (playfix-1222)
	_same(t, s, ps, "Protected", ally, "Protected", ally, "opening protection")
	TP._open(s)
	_look(ps)
	_same(t, s, ps, "At war", offers, "At war", offers, "war")
	_press(t, s, ps, 0, "pact_offer_1_1", "Offer peace")
	_same(t, s, ps, "At war, you offered peace", ["Take back"], "At war, offers peace", ["Accept", "Decline"], "offer")
	_press(t, s, ps, 0, "pact_withdraw_1", "Take back")
	_same(t, s, ps, "At war", offers, "At war", offers, "taken back")
	_press(t, s, ps, 1, "pact_offer_2_0", "Offer alliance")
	_same(t, s, ps, "At war, offers an alliance", ["Accept", "Decline"], "At war, you offered an alliance", ["Take back"], "alliance offer")
	_press(t, s, ps, 0, "pact_decline_1", "Decline")
	_same(t, s, ps, "At war", offers, "At war", offers, "declined")
	_press(t, s, ps, 0, "pact_offer_1_1", "Offer peace")
	_press(t, s, ps, 1, "pact_accept_0", "Accept")
	t.check(s.relations.pact_of(0, 1) == Rel.PACT_PEACE and not s.relations.pair_war(0, 1, s.tick), "the sim is at peace")
	_same(t, s, ps, "Peace", ["Offer alliance", "Break"], "Peace", ["Offer alliance", "Break"], "peace")
	_press(t, s, ps, 1, "pact_offer_2_0", "Offer alliance")
	_press(t, s, ps, 0, "pact_accept_1", "Accept")
	_same(t, s, ps, "Allies", ["Break"], "Allies", ["Break"], "allies")
	_press(t, s, ps, 0, "pact_break_1", "Break")
	t.check(s.relations.pact_left(0, 1, s.tick) == 0, "the first press of Break only asks")
	t.check(_line(ps[0], 1) == "In 1 day you can fight again. Everyone hears it.", "asked: what breaking does: '%s'" % _line(ps[0], 1))
	t.check(_btns(ps[0], 1) == ["Break it?"], "break asked: %s" % [_btns(ps[0], 1)])
	t.check(_line(ps[1], 0) == "Allies" and _btns(ps[1], 0) == ["Break"], "nothing moved for Sam: '%s'" % _line(ps[1], 0))
	_press(t, s, ps, 0, "pact_break_1", "Break it?")
	_same(t, s, ps, "Alliance ends in 1 day", offers, "Alliance ends in 1 day", offers, "broken")
	s.tick += 750 * 10
	_look(ps)
	_same(t, s, ps, "Alliance ends in 14 game hours", offers, "Alliance ends in 14 game hours", offers, "ten hours on")
	_press(t, s, ps, 1, "pact_offer_1_0", "Offer peace")
	_same(t, s, ps, "Alliance ends in 14 game hours, offers peace", ["Accept", "Decline"], "Alliance ends in 14 game hours, you offered peace", ["Take back"], "offer in the notice")
	_press(t, s, ps, 0, "pact_accept_1", "Accept")
	_same(t, s, ps, "Peace", ["Offer alliance", "Break"], "Peace", ["Offer alliance", "Break"], "a new peace ends the notice")
	_press(t, s, ps, 1, "pact_break_0", "Break")
	_press(t, s, ps, 1, "pact_break_0", "Break it?")
	s.tick += Rel.PACT_NOTICE_TICKS - 1
	_look(ps)
	_same(t, s, ps, "Peace ends in 1 game hour", offers, "Peace ends in 1 game hour", offers, "the last hour")
	s.tick += 1
	s.relations.pact_step(s)
	s._rel_sync()
	_look(ps)
	_same(t, s, ps, "At war", offers, "At war", offers, "over")
	# a press rests the buttons until the sim has run it: no double send
	var sent: Array = []
	s.net_out = func(c): sent.append(c)
	ps[0].buttons["pact_offer_1_1"].pressed.emit()
	t.check(sent.size() == 1 and String(sent[0].type) == "pact" and ps[0].buttons["pact_offer_1_1"].disabled, "sent once, then the buttons rest: %s" % [sent])
	s.net_out = null
	for p in ps:
		p.queue_free()
	MU._done()

## The whole button table: every pact (none, peace, peace ending, allied, alliance ending) with every open offer (none, mine,
## theirs, of either kind, and one each way), both players' lists. The sim is asked about every order there is: it must take
## each order that has a button, and each order it takes must have a button. The only exceptions, all while an offer is
## open: the second offer, my own offer to take back while theirs asks for an answer, and "offer what they offered"
## (that is Accept). Each of those is there as soon as the open offer is answered or taken back.
func scene_test_pacts_ui_button_table(t) -> void:
	var w := _world(t)
	if w.is_empty():
		return
	var s = w[0]
	s.step()
	TP._open(s)
	var r = s.relations
	var n: int = s.tick
	var ps: Array = []
	for me in 2:
		var p = PlayersPanel.new()
		t.root.add_child(p)
		p.open(_session(s, me))
		ps.append(p)
	# [pact, ending] and [offer of 0 to 1, offer of 1 to 0]
	var put := func(st: Array) -> bool:
		r.clear_pacts(0)
		if st[0] > 0:
			r.pact(0, 1, "offer", st[0], n)
			r.pact(1, 0, "accept", st[0], n)
		if st[1]:
			r.pact(0, 1, "break", st[0], n)
		var ok := true
		if st[2] > 0:
			ok = not r.pact(0, 1, "offer", st[2], n).has("err")
		if ok and st[3] > 0:
			ok = r.pact(1, 0, "offer", st[3], n).get("did", "") == "offer"
		return ok
	var seen := 0
	for base in [[0, false], [1, false], [1, true], [2, false], [2, true]]:
		for offs in [[0, 0], [1, 0], [2, 0], [0, 1], [0, 2], [1, 2], [2, 1]]:
			var st: Array = base + offs
			if not put.call(st):
				continue          # the sim takes no such offer in this state
			seen += 1
			_look(ps)
			for me in 2:
				var o := 1 - me
				var mine: int = st[2 + me]
				var theirs: int = st[2 + o]
				var v: Dictionary = PlayersPanel.pact_view(s, me, o)
				t.check(_btns(ps[me], o) == v.buttons.map(func(b): return b[0]), "%s, player %d: the list shows %s" % [st, me, _btns(ps[me], o)])
				var shown := {}
				for b in v.buttons:
					shown["%s %d" % [b[1], b[2]]] = true
				for op in ["offer", "accept", "decline", "withdraw", "break"]:
					for kind in [1, 2]:
						put.call(st)
						var takes: bool = not r.pact(me, o, op, kind, n).has("err")
						var key := "%s %d" % [op, kind]
						var hidden: bool = (op == "offer" and (mine > 0 or theirs > 0)) or (op == "withdraw" and theirs > 0)
						if shown.has(key):
							t.check(takes, "%s, player %d: a button for '%s', but the sim refuses it" % [st, me, key])
						elif takes:
							t.check(hidden, "%s, player %d: the sim takes '%s', but there is no button (%s)" % [st, me, key, shown.keys()])
				put.call(st)
	t.check(seen >= 20, "%d states looked at" % seen)
	for p in ps:
		p.queue_free()
	MU._done()

func scene_test_pacts_ui_hidden_and_offline(t) -> void:
	var w := _world(t)
	if w.is_empty():
		return
	var s = w[0]
	s.step()
	TP._open(s)
	var f := _session(s, 0)
	f.list[1].online = false
	f.list[2].banned = true
	f.list[2].online = false
	var p = PlayersPanel.new()
	t.root.add_child(p)
	p.open(f)
	t.check(_line(p, 1) == "At war" and not p.buttons["pact_offer_1_1"].disabled and not p.buttons["pact_offer_2_1"].disabled, "offline: the state shows, an offer can be sent and waits for them")
	t.check(String(p.buttons["pact_offer_1_1"].tooltip_text).contains(PlayersPanel.AWAY_WAITS), "and the button says so: %s" % p.buttons["pact_offer_1_1"].tooltip_text)
	t.check(_line(p, 2) == "" and _btns(p, 2).is_empty(), "nothing for a banned player")
	s.relations.pvp_setting = false
	p.refresh_pacts()
	t.check(_line(p, 1) == "" and _btns(p, 1).is_empty() and not p.buttons.has("pact_offer_1_1"), "PvP off: no pacts at all")
	p.queue_free()
	var one = Sim.new()
	one.new_game(WB.SEED_B)
	t.check(PlayersPanel.pact_view(one, 0, 0).is_empty() and PlayersPanel.pact_view(one, 0, 1).is_empty(), "single player: nothing")
	MU._done()

## Right-click and the Attack tool on a partner's soldier: a toast with the reason, nothing sent, the tool stays.
func scene_test_pacts_ui_map_refuses_attack(t) -> void:
	var w := WB._duo(t, WB.SEED_B)
	if w.is_empty():
		return
	var s = w[0]
	s.step()
	TP._open(s)
	var h: Vector2i = s.players[0].colony.home
	var at: Vector2i = s._raid_spawn_tile(h.x, h.y + 10)
	WB._apply_now(s, [CA.army_spawn(0, "militia", 1, at.x, at.y, 4), CA.army_spawn(0, "militia", 16, at.x + 12, at.y, 1)])
	var sq := WT._squad_of(s, 1)
	var foe: int = s.army.squads.members[WT._squad_of(s, 16)][0]
	var chips = SquadChips.new()
	t.root.add_child(chips)
	chips.setup(s, 0)
	var m := HudMain.new()
	m.hud = Hud.new()
	m.map_view = MO.StubMap.new()
	m.map_view.origin = Vector2(s.army.x[foe] / float(Defs.SUB), s.army.y[foe] / float(Defs.SUB))
	t.root.add_child(m)
	var ov = Overlay.new()
	t.root.add_child(ov)
	ov.setup(m, chips, s, 0)
	var got: Array = []
	ov.command.connect(func(c): got.append(c))
	chips.select_only(sq)
	var sp: Vector2 = ov.to_screen(s.army.x[foe] / float(Defs.SUB), s.army.y[foe] / float(Defs.SUB))
	for war in [true, false]:
		if not war:
			TP._make(s, "peace")
		got.clear()
		ov.map_input(MO._btn(MOUSE_BUTTON_RIGHT, true, sp))
		ov.map_input(MO._btn(MOUSE_BUTTON_RIGHT, false, sp))
		ov.start_tool("attack")
		ov.map_input(MO._btn(MOUSE_BUTTON_LEFT, true, sp))
		ov.map_input(MO._btn(MOUSE_BUTTON_LEFT, false, sp))
		if war:
			t.check(got.size() == 2 and got[0].op == "attack" and got[1].op == "attack" and m.hud.said.is_empty(), "at war both clicks attack: %s" % [got])
		else:
			var no := "You have a peace with Sam. Break it first."
			t.check(got.is_empty() and m.hud.said == [no, no], "at peace both are refused: sent %s, said %s" % [got, m.hud.said])
			var from: int = s.events.size()
			WB._apply_now(s, [WB._by(CA.army_order(0, [sq], "attack", -1, -1, -1, -1, foe), 0)])
			t.check(TP._heard(s, from, 0) == [no], "the sim says the same: %s" % [TP._heard(s, from, 0)])
	for n in [ov, chips, m]:
		n.queue_free()

## The air panel's own check gives the same reason for a strike on a partner's town, and none for a flight there.
func scene_test_pacts_ui_air_refuses_strike(t) -> void:
	var d := TA.air_arena()
	if not TA.ok(t, d):
		return
	var o := TA.one_plane(t, d)
	if o.is_empty():
		return
	var s = o[0]
	var h: Vector2i = s.players[0].colony.home
	if s.players.size() < 2 and s.add_player("Sam", "Free Folk", 1) == null:
		s.add_player("Sam", "Free Folk", 1, s.find_landing(posmod(h.x + 400, Defs.WORLD_W), h.y))
	t.check(s.players.size() == 2, "a second colony")
	if s.players.size() != 2:
		return
	TP._open(s)
	var rig: Array = AU.new()._air_rig(t, s, h)
	rig[1].select_only(int(o[3]))
	var ap = rig[0].air
	ap.sq = int(o[3])
	var hut = s.players[1].colony.buildings[0]
	hut.x = posmod(h.x + 30, Defs.WORLD_W)      # (a house of Sam's within fuel range of my airport)
	hut.y = h.y - 20
	var at := Vector2i(int(hut.x), int(hut.y))
	var war: String = ap.check("strike", at)
	t.check(war == "", "at war the strike may fly (%s)" % war)
	s.relations.pact(0, 1, "offer", Rel.PACT_ALLY, s.tick)
	s.relations.pact(1, 0, "accept", Rel.PACT_ALLY, s.tick)
	s._rel_sync()
	var got: String = ap.check("strike", at)
	t.check(got == "You are allied with Sam. Break it first.", "allied: '%s'" % got)
	t.check(ap.check("go", at) == "", "a flight there is fine: %s" % ap.check("go", at))
	AU._free_rig(rig)

# --- The whole list on the screen (lane pacts-2) ------------------------------------------------------------------

## 16 letters is the most the title lets you type, for a name and for a house.
const LONG := [["Owen", "Riverfolk"], ["Alexandrina Wolf", "Northwatch Realm"], ["Leo", "Ashen Clans"],
	["Maximiliano Wuhl", "Emberfall Empire"], ["Kai", "Stonehold"], ["Bartholomew Gage", "Tidewater League"]]
const STATES := ["war", "offers", "peace", "peace_offers", "allied", "notice", "ending", "protected"]

## Every pair of colonies in one state. "offers" / "peace_offers" / "notice": the even ones offer to the odd ones, so
## each list holds both an offer to answer and one to take back. Reads and writes only the pacts.
static func put_state(s, state: String) -> void:
	var r = s.relations
	var n: int = s.players.size()
	for i in n:
		r.clear_pacts(i)
		r.cols[i * Rel.K_N + Rel.K_PROT_UNTIL] = s.tick + 9000 if state == "protected" else 0
	for a in n:
		for b in range(a + 1, n):
			var by := a if (a + b) % 2 == 0 else b
			var to := a + b - by
			var kind: int = {"peace": Rel.PACT_PEACE, "peace_offers": Rel.PACT_PEACE, "allied": Rel.PACT_ALLY, "notice": Rel.PACT_ALLY, "ending": Rel.PACT_ALLY}.get(state, 0)
			if kind != 0:
				r.pact(by, to, "offer", kind, s.tick)
				r.pact(to, by, "accept", kind, s.tick)
			if state in ["notice", "ending"]:
				r.pact(to, by, "break", kind, s.tick)
			if state in ["offers", "peace_offers", "notice", "protected"]:
				r.pact(by, to, "offer", Rel.PACT_ALLY, s.tick)

## What is wrong with the open list on a screen of `win`: outside it, words cut, a button smaller than its words, or
## two things on one line over each other. Empty = all of it can be read.
static func fit(p, win: Vector2) -> Array:
	var bad: Array = []
	var k := float(GameTheme.ui_scale)
	var box: Rect2 = p.panel.get_global_rect()
	if box.position.x < 4.0 or box.position.y < 0.0 or box.end.x > win.x - 4.0 or box.end.y > win.y:
		bad.append("panel %s outside %s" % [box, win])
	for l: Label in p.panel.find_children("*", "Label", true, false):
		if l.is_visible_in_tree() and l.autowrap_mode == TextServer.AUTOWRAP_OFF and (PlayersPanel.text_art(l) - 1.0) * k > l.size.x + k:
			bad.append("'%s' cut to %.0f px" % [l.text, l.size.x])
	for b: Button in p.panel.find_children("*", "Button", true, false):
		if b.is_visible_in_tree() and (b.get_combined_minimum_size().x > b.size.x + 0.5 or not box.grow(0.5).encloses(b.get_global_rect())):
			bad.append("button '%s' at %s" % [b.text, b.get_global_rect()])
	for h: HBoxContainer in p.panel.find_children("*", "HBoxContainer", true, false):
		var x := -INF
		for c in h.get_children():
			if c is Control and c.is_visible_in_tree():
				var g: Rect2 = c.get_global_rect()
				if g.position.x < x - 0.5:
					bad.append("%s/%s starts under its neighbour" % [h.name, c.name])
				x = g.end.x
	var y := -INF
	for c in p.list_box.get_children():
		if c is Control and c.is_visible_in_tree():
			if c.get_global_rect().position.y < y - 0.5:
				bad.append("%s over the line above" % c.name)
			y = c.get_global_rect().end.y
	return bad

## 2, 4 and 6 players with the longest names a player can type, every pact state, the host's list and a guest's, at
## 1280x720 and 1920x1080: nothing outside the window, nothing cut, nothing over its neighbour.
func scene_test_pacts_ui_list_fits(t) -> void:
	var w := _world(t)
	if w.is_empty():
		return
	var s = w[0]
	var home: Vector2i = s.players[0].colony.home
	for i in range(3, 6):
		if s.add_player(String(LONG[i][0]), String(LONG[i][1]), i) == null:
			s.add_player(String(LONG[i][0]), String(LONG[i][1]), i, s.find_landing(posmod(home.x + 300 * i, Defs.WORLD_W), home.y))
	t.check(s.players.size() == 6, "six colonies: %d" % s.players.size())
	if s.players.size() != 6:
		return
	for q in s.players:
		q.goals.active = "roof"                    # the longest goal name
	var keep: int = GameTheme.ui_scale
	for vp: Vector2i in [Vector2i(1280, 720), Vector2i(1920, 1080)]:
		var sv := PE._viewport(t, vp)
		for me in 2:
			for n: int in [2, 4, 6]:
				var f := _session(s, me)
				f.list = f.list.slice(0, n)
				for i in n:
					f.list[i]["name"] = LONG[i][0]
					f.list[i]["civ"] = LONG[i][1]
					f.list[i]["online"] = i != 2
				var p = PlayersPanel.new()
				sv.add_child(p)
				PE._scale(p)
				p.open(f)
				for state: String in STATES:
					put_state(s, state)
					p.refresh_pacts()
					PE._layout(p.root)
					var bad := fit(p, Vector2(vp))
					t.check(bad.is_empty(), "%s, %d players, %s's list, %s: %s" % [vp, n, "host" if me == 0 else "guest", state, bad])
					var o := 1 - me
					t.check(_line(p, o) == _want(s, me, o) and _btns(p, o).size() >= 1, "%s: '%s' %s" % [state, _line(p, o), _btns(p, o)])
					for i in n:
						t.check(p.buttons.has("letter_%d" % i) == (i != me), "%s: Write letter on every row but mine (%d)" % [state, i])
				# the name columns themselves are wide enough: not only thanks to a long status line widening the panel
				for i in n:
					for col: String in ["Name", "Civ"]:
						var l: Label = p.rows[i].get_node(col)
						t.check(l.get_combined_minimum_size().x >= (PlayersPanel.text_art(l) - 1.0) * GameTheme.ui_scale,
							"%s, %d players: '%s' needs %.0f art px, its column has %.0f px" % [vp, n, l.text, PlayersPanel.text_art(l) - 1.0, l.get_combined_minimum_size().x])
				if me == 0:
					p.buttons["ban_1"].pressed.emit()
					PE._layout(p.root)
					t.check(fit(p, Vector2(vp)).is_empty(), "%s, %d players, Ban for good?: %s" % [vp, n, fit(p, Vector2(vp))])
				p.close()
				p.free()
		PE._done(sv, keep)
	Contract.unbind_net()
	Contract.me_override = -1
