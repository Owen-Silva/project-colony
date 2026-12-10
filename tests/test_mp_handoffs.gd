extends RefCounted
## MP-UI hand-offs (lane mp-ui-6): sim/citizens/ui_api.gd reads MY colony and orders (Contract.colony /
## Contract.orders: players[me] in multiplayer, sim.colony / sim.orders in single player), and the Colony overview's
## Players button (multiplayer only, as the People screen's). Every test resets Contract (me_override = -1, no net)
## and Sim.citizens_new_worlds = false before it returns.

const Sim = preload("res://sim/sim.gd")
const Defs = preload("res://sim/defs.gd")
const UiApi = preload("res://sim/citizens/ui_api.gd")
const Contract = preload("res://ui/contract.gd")
const Overview = preload("res://ui/overview.gd")
const PlayersPanel = preload("res://ui/players_panel.gd")
const MpUi = preload("res://tests/test_mp_ui.gd")   # FakeSession / _three / _done

const R = Defs.Res
const SEED := 4242

## Two players with citizens on: player 0 holds 11 logs, player 1 holds 37 (as tests/test_mp_screens.gd).
static func _duo_cit(t):
	Sim.citizens_new_worlds = true
	var s = Sim.new()
	s.new_game(SEED)
	var p = s.add_player("Sam", "Free Folk", 1)
	if p == null:
		var h: Vector2i = s.players[0].colony.home
		p = s.add_player("Sam", "Free Folk", 1, s.find_landing(posmod(h.x + 400, Defs.WORLD_W), h.y))
	Sim.citizens_new_worlds = false
	t.check(p != null and s.players.size() == 2, "a second player landed")
	if p == null:
		return null
	s.colony.stock[R.LOGS] = 11
	s.players[1].colony.stock[R.LOGS] = 37
	return s

static func _logs_total(rows: Array) -> int:
	for row in rows:
		if int(row[0]) == R.LOGS:
			return int(row[3])
	return -1

func test_mp_handoff_ui_api_reads_me(t) -> void:
	var s = _duo_cit(t)
	if s == null:
		return
	var c1 = s.players[1].colony
	t.check(s.colony.cit != null and c1.cit != null, "both colonies have citizens")
	t.check(UiApi.my_colony(s) == s.colony, "single player: my_colony is sim.colony (the old read)")
	t.check(UiApi.my_orders(s) == s.orders, "single player: my_orders is sim.orders (the old read)")
	t.check(UiApi.cit(s) == s.colony.cit, "single player: cit is sim.colony.cit")
	t.check(_logs_total(UiApi.stock_rows(s)) == 11, "single player: stock rows show player 0's 11 logs")
	Contract.me_override = 1
	t.check(UiApi.my_colony(s) == c1, "me 1: my_colony is player 1's colony")
	t.check(UiApi.my_orders(s) == Contract.orders(s), "me 1: my_orders is Contract.orders (player 1's)")
	t.check(UiApi.cit(s) == c1.cit and UiApi.on(s), "me 1: cit is player 1's citizens")
	var got := _logs_total(UiApi.stock_rows(s))
	t.check(got == 37, "me 1: stock rows show player 1's 37 logs, got %d" % got)
	Contract.me_override = -1
	t.check(_logs_total(UiApi.stock_rows(s)) == 11, "back to me 0: 11 logs again")
	t.check(UiApi.my_colony(null) == null and UiApi.cit(null) == null and not UiApi.on(null), "null sim: null, off")

func scene_test_mp_handoff_overview_players_button(t) -> void:
	MpUi._done()
	var s = Sim.new()
	s.new_game(SEED)
	var ov = Overview.new()
	t.root.add_child(ov)
	ov.open(s)
	t.check(ov.players_btn != null and not ov.players_btn.visible, "single player: no Players button on the overview")
	ov.close()
	var fs = MpUi._three()
	Contract.bind_net(fs)
	ov.open(s)
	t.check(ov.players_btn.visible, "multiplayer: Players button shown on the overview")
	ov.players_btn.pressed.emit()
	var p = PlayersPanel.find(ov)
	t.check(p != null and p.is_open() and p.session == fs and p.rows.size() == 3, "overview's Players button opens the panel")
	ov.close()
	t.check(p != null and not p.is_open(), "closing the overview closes the panel")
	Contract.unbind_net()
	ov.open(s)
	t.check(not ov.players_btn.visible, "session gone: the button hides again")
	ov.close()
	if p != null:
		p.queue_free()
	ov.queue_free()
	MpUi._done()
