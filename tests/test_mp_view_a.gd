extends RefCounted
## MP-VIEW lane A (colony_view): a one-player world makes none of the MP extras; a shared world draws the other present
## hero (pooled rig), a name plate per present hero in its owner colour (mine first), every colony's buildings and an
## owner standard per colony; a guest (me = 1) sees pid 0 as the other hero; an offline hero is parked.

const Sim = preload("res://sim/sim.gd")
const Defs = preload("res://sim/defs.gd")
const ColonyView = preload("res://game/colony_view.gd")
const MeView = preload("res://game/me_view.gd")
const Fogw = preload("res://tests/test_mp_view_fogw.gd")

func _view(s):
	var cv = ColonyView.new()
	cv.sim = s
	cv.ysort = Node2D.new()
	cv.shadows = Node2D.new()
	cv.ysort.add_child(cv.hero_node)
	cv.shadows.add_child(cv._hero_shadow)
	return cv

func _done(cv) -> void:
	cv.ysort.free()
	cv.shadows.free()
	cv.free()

func test_mp_view_a_one_player_has_no_extras(t) -> void:
	var s = Sim.new()
	s.new_game(31337)
	var cv = _view(s)
	cv.update_sprites(0.016)
	cv.update_sprites(0.016)
	t.check(cv._others.is_empty() and cv._flags.is_empty() and cv._names == null and not cv._mp_shown and cv._hv.is_empty(),
		"N=1: no other-hero rigs, standards, name layer or scratch")
	_done(cv)

func test_mp_view_a_shared_world(t) -> void:
	var s = Sim.new()
	s.new_game(31337)
	s.add_player("Bea", "", 1)
	t.check(s.players.size() == 2 and s.players[1].colony != null, "a second player with a colony")
	for pid in 2:                               # PvP fog (lane mp-view-fogw): each sees the other's colony and hero
		var o = s.players[1 - pid]
		Fogw.reveal(s.players[pid].explore, o.colony.home.x, o.colony.home.y, 48, true)
		Fogw.reveal(s.players[pid].explore, int(o.hero.x) / Defs.SUB, int(o.hero.y) / Defs.SUB, 8, true)
	var cv = _view(s)
	cv.update_sprites(0.016)
	t.check(cv._others.size() == 1 and cv._others[0].on and cv._others[0].n.visible, "the other hero has a visible rig")
	t.check(cv._name_n == 2 and cv._name_pid[0] == 0 and cv._name_pid[1] == 1, "two plates, mine first (%d)" % cv._name_n)
	t.check(cv._name_txt[1] == "Bea" and cv._name_col[1] == MeView.color(s, 1), "Bea's plate: her name in her colour")
	var all := true
	for pl in s.players:
		for b in pl.colony.buildings:
			all = all and cv._bld.has(b.id)
	t.check(all, "every colony's buildings are drawn")
	t.check(cv._flags.size() == 2 and cv._flags[0].visible and cv._flags[1].visible and cv._flags[0].texture != cv._flags[1].texture,
		"an owner standard per colony, each in its owner's colour")
	cv.me = 1                                   # a guest: pid 0 is the other hero
	cv.update_sprites(0.016)
	t.check(cv._name_pid[0] == 1 and cv._name_pid[1] == 0 and cv._others[0].on, "me = 1: my plate first, pid 0 drawn as the other hero")
	cv.me = 0
	s.players[1].present = false                # offline: not drawn, no plate
	cv.update_sprites(0.016)
	t.check(not cv._others[0].on and not cv._others[0].n.visible and cv._name_n == 1, "an offline hero is parked")
	cv.reset()
	t.check(not cv._mp_shown and not cv._flags[0].visible and cv._name_n == 0, "reset parks every MP extra")
	_done(cv)
