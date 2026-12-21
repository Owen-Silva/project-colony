extends "res://tools/mp_ui_shots.gd"
## Pacts in the players list (lane pacts), over a running game: a second Sim with 6 colonies holds one pact state per
## row. Shots at 1920x1080 and 1280x720: pacts_host (war, peace offered, peace, allies, notice), pacts_client (the
## other side: Accept / Decline, longest texts), pacts_ask (Break it?), pacts_protected (opening protection),
## pacts_toast (the refusal). lane pacts-2: fit_<players>p_<state>: the host's list with 2, 4 and 6 players and the
## longest names, one state each; fit_guest_<players>p_notice: a guest's. Each logs the panel's box against the window
## and what is cut or overlaps ("PACTS FIT ok|BAD").
## Usage: <godot> --path . --resolution 1920x1080 -s tools/pacts_shots.gd -- --phase=game --no-title --out=DIR

const Sim = preload("res://sim/sim.gd")
const Rel = preload("res://sim/army/relations.gd")
const Defs = preload("res://sim/defs.gd")
const TU = preload("res://tests/test_pacts_ui.gd")
const NAMES := ["Owen", "Mia", "Leo", "Alexandrina Wolf", "Kai", "Maximiliano Wu"]
const CIVS := ["Riverfolk", "Stonehold", "Ashen Clans", "Northwatch Frontier", "Emberfall", "Tidewater"]

class Ls extends RefCounted:
	var sim = null

class PactSession extends "res://tools/mp_ui_shots.gd".FakeSession:
	var ls = null

var _w = null

func _world() -> void:
	if _w != null:
		return
	_w = Sim.new()
	_w.new_game(4242)
	_w.players[0].name = NAMES[0]
	var h: Vector2i = _w.players[0].colony.home
	for i in range(1, 6):
		if _w.add_player(NAMES[i], CIVS[i], i) == null:
			_w.add_player(NAMES[i], CIVS[i], i, _w.find_landing(posmod(h.x + 300 * i, Defs.WORLD_W), h.y))
	print("PACTS SHOT world players=%d" % _w.players.size())

## Owen (0): Mia at war, Leo offers peace, Alexandrina at peace, Kai allied, Maximiliano's alliance is ending and he
## offers a new one. The client view is Maximiliano's (5).
func _states() -> void:
	_world()
	var r = _w.relations
	for i in 6:
		r.clear_pacts(i)
		r.cols[i * Rel.K_N + Rel.K_PROT_UNTIL] = 0
	var t: int = _w.tick
	r.pact(2, 0, "offer", Rel.PACT_PEACE, t)
	for x in [[0, 3, Rel.PACT_PEACE], [0, 4, Rel.PACT_ALLY], [0, 5, Rel.PACT_ALLY], [5, 3, Rel.PACT_ALLY], [5, 1, Rel.PACT_PEACE]]:
		r.pact(x[0], x[1], "offer", x[2], t)
		r.pact(x[1], x[0], "accept", x[2], t)
	r.pact(0, 5, "break", Rel.PACT_ALLY, t)
	r.pact(5, 0, "offer", Rel.PACT_ALLY, t)
	r.pact(5, 3, "break", Rel.PACT_ALLY, t)
	r.pact(3, 5, "offer", Rel.PACT_ALLY, t)
	r.pact(5, 4, "offer", Rel.PACT_ALLY, t)

func _sess(me: int) -> PactSession:
	var f := PactSession.new()
	f.role = "host" if me == 0 else "client"
	f.my_pid = me
	f.ls = Ls.new()
	f.ls.sim = _w
	if me != 0:
		f.code = ""
	for i in _w.players.size():
		f.list.append(_p(i, NAMES[i], CIVS[i], i != 1, i == me, i == 0, 40 + 55 * i))
	return f

func _show(me: int) -> void:
	PlayersPanel.shared(_hud()).open(_sess(me))

func _fit(name: String) -> void:
	var p = PlayersPanel.shared(_hud())
	var box: Rect2 = p.panel.get_global_rect()
	var win: Vector2 = root.get_visible_rect().size
	var bad: Array = TU.fit(p, win)
	print("PACTS FIT %s %s box=%s window=%s %s" % ["ok" if bad.is_empty() else "BAD", name, box, win, bad])
	for i in 6:
		var l = p.list_box.get_node_or_null("Line_%d" % i)
		if l != null:
			print("PACTS LINE %s %d '%s' %s" % [name, i, l.get_node("Pact").text, l.get_node("PactButtons").get_children().map(func(b): return b.text)])
	_shot(name)

## The list of `me` with the first n players, all pairs in one state (tests/test_pacts_ui.gd).
func _case(n: int, state: String, me: int) -> void:
	TU.put_state(_w, state)
	var f := _sess(me)
	f.list = f.list.slice(0, n)
	for i in n:
		f.list[i]["name"] = TU.LONG[i][0]
		f.list[i]["civ"] = TU.LONG[i][1]
	PlayersPanel.shared(_hud()).open(f)

func _game_steps(tag: String) -> void:
	_q.append([0.1, func(): _start_roster()])
	_q.append([0.1, func(): _states()])
	_q.append([0.1, func(): _show(0)])
	_q.append([0.8, func(): _fit("pacts_host_%s" % tag)])
	_q.append([0.1, func(): PlayersPanel.shared(_hud()).buttons["pact_break_4"].pressed.emit()])
	_q.append([0.6, func(): _fit("pacts_ask_%s" % tag)])
	_q.append([0.1, func(): _show(5)])
	_q.append([0.8, func(): _fit("pacts_client_%s" % tag)])
	for n in [2, 4, 6]:
		for state in ["war", "offers", "peace", "allied", "notice", "ending"]:
			_q.append([0.1, func(): _case(n, state, 0)])
			_q.append([0.6, func(): _fit("fit_%dp_%s_%s" % [n, state, tag])])
		_q.append([0.1, func(): _case(n, "notice", 1)])
		_q.append([0.6, func(): _fit("fit_guest_%dp_notice_%s" % [n, tag])])
	_q.append([0.1, func(): _protect()])
	_q.append([0.8, func(): _fit("pacts_protected_%s" % tag)])
	_q.append([0.1, func(): PlayersPanel.shared(_hud()).close()])
	_q.append([0.1, func(): _hud().toast("You have a peace with Alexandrina Wolf. Break it first.")])
	_q.append([0.4, func(): _shot("pacts_toast_%s" % tag)])

func _protect() -> void:
	for i in 6:
		_w.relations.clear_pacts(i)
		_w.relations.cols[i * Rel.K_N + Rel.K_PROT_UNTIL] = _w.tick + 9000
	_show(0)
