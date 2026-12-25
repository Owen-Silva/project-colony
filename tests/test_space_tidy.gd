extends RefCounted
## Lane space-tidy: small leftovers of the space part.

const Defs = preload("res://sim/defs.gd")
const Commands = preload("res://sim/commands.gd")
const Flights = preload("res://sim/space/flights.gd")
const Orbit = preload("res://sim/space/orbit.gd")
const Drops = preload("res://sim/space/drops.gd")
const Manifest = preload("res://sim/space/manifest.gd")
const Down = preload("res://tests/test_orbit_drops.gd")
const NC = preload("res://tests/test_no_colony_player.gd")
const News = preload("res://tests/test_news_said.gd")
const GameTheme = preload("res://ui/game_theme.gd")
const SpaceView = preload("res://game/space_view.gd")

func _main_at(t, vp := Vector2i(1280, 720)):
	var sv := SubViewport.new()
	sv.size = vp
	t.root.add_child(sv)
	var m = load("res://game/main.gd").new()
	m.show_title = false
	m.save_dir = t.tmp_dir + "space_tidy_saves/"
	m.worlds_dir = t.tmp_dir + "space_tidy_worlds/"
	sv.add_child(m)
	m.quick_path = m.save_dir + "quick.json"
	m._update_hud()
	return m

## Red without SpaceView.settle() in game/main.gd _exit_tree: the worker outlives the game.
func scene_test_space_tidy_closing_waits_for_the_pad_pictures(t) -> void:
	var keep: int = GameTheme.ui_scale
	var m = _main_at(t)
	SpaceView.finish()                    # a worker of the game's own, if there is one, is done
	SpaceView._tex = {}                   # as in a game that has not seen a pad yet
	t.check(not SpaceView.ready() and SpaceView._task >= 0, "setup: the worker draws")
	var id: int = SpaceView._task
	var t0 := Time.get_ticks_msec()
	var sv: Node = m.get_parent()
	t.root.remove_child(sv)
	var ms := Time.get_ticks_msec() - t0
	print("SPACETIDY closing with the worker at work took %d ms" % ms)
	t.check(SpaceView._task == -1, "nobody waited for worker %d" % id)
	if SpaceView._task >= 0:
		SpaceView.finish()
	sv.free()                             # at once: what the menus put off to the end of the frame needs a window
	GameTheme.ui_scale = keep
	t0 = Time.get_ticks_msec()
	SpaceView.finish()                    # the next game has its pictures
	print("SPACETIDY all pictures of the pad took %d ms" % (Time.get_ticks_msec() - t0))
	t.check(SpaceView.ready() and SpaceView._tex.has("rocket"), "drawn again")

# --- An order that is refused --------------------------------------------------------------------------------------------

## Every kind of space order, for a ship that is not there: [the order, who takes it].
func _refused(u) -> Array:
	return [
		["land", func(): Flights.order(u, Commands.space_land(0, 77, 5, 5))],
		["launch", func(): Flights.order(u, Commands.space_launch(0, -77, 0, 5, 5))],
		["load", func(): Flights.order(u, Commands.space_load(0, -77, {"hero": true}))],
		["route", func(): Flights.order(u, Commands.space_route(0, 77, 0, {}))],
		["orbit", func(): Orbit.order(u, Commands.orbit_go(0, 77, 0))],
		["drop", func(): Orbit.order(u, Commands.orbit_drop(0, 77, 5, 5))]]

## The answer is up at once, in front of the news that waits; the news is not lost, and news of the space part is no answer.
## Red without `raw in sim.answers` in game/main.gd _say_events, and without Flights.refuse in the two order functions.
func scene_test_space_tidy_a_refusal_is_an_answer(t) -> void:
	var keep: int = GameTheme.ui_scale
	var m = _main_at(t)
	var u = m.uni
	for q in _refused(u):
		News._quiet(m)
		m.sim.event("news one")
		m.sim.event("news two")
		m._update_hud()
		t.check(m.hud.toast_text() == "news one", "%s: up is '%s'" % [q[0], m.hud.toast_text()])
		News._pass(m.hud, 300)
		var h: int = m.sim.state_hash()
		q[1].call()
		t.check(m.sim.events.size() == 1 and m.sim.answers == m.sim.events, "%s: one line, marked: %s %s" % [q[0], m.sim.events, m.sim.answers])
		if m.sim.events.is_empty():
			continue
		var why: String = m.sim.events[0]
		t.check(m.sim.state_hash() == h, "%s: the mark is in the hash" % q[0])
		m._update_hud()
		print("SPACETIDY refused %s: '%s'" % [q[0], why])
		t.check(m.hud.toast_text() == why, "%s: the answer is up at once: '%s'" % [q[0], m.hud.toast_text()])
		t.check(m.sim.answers.is_empty(), "%s: said once" % q[0])
		t.check(News._texts(News._watch(m, 9000)) == [why, "news one", "news two"], "%s: and the news comes after it" % q[0])
	News._quiet(m)
	m.sim.event("news one")
	m._update_hud()
	News._pass(m.hud, 300)
	Flights.tell(u, 0, -1, Flights.E_LEFT)
	t.check(m.sim.answers.is_empty(), "news is no answer")
	m._update_hud()
	t.check(m.hud.toast_text() == "news one" and m.hud.news_waiting() == [Flights.E_LEFT], "news waits: '%s', %s" % [m.hud.toast_text(), m.hud.news_waiting()])
	m.get_parent().queue_free()
	GameTheme.ui_scale = keep

# --- Soldiers from orbit and the town that falls -------------------------------------------------------------------------

## A town destroyed by soldiers from orbit whose player has none there: its share goes into their bag, as when they rob it.
## Red with the old `if kp != null and kp.colony != null` in sim/sim.gd _rel_restart: they get nothing.
func test_space_tidy_a_fallen_town_pays_soldiers_from_orbit(t) -> void:
	var lone: Array = Down._guest()
	Down._hard(lone[0])
	Down._open(lone[0], [0])
	Drops.land(lone[0], 1, 0, [Down._made(12)], NC._land(lone[0], lone[1], 60))
	print("SPACETIDY the only town there falls to them: %s" % lone[0].relations.building_lost(1, 0, false, false, 0, lone[0].tick))
	# [what stands in the town, what they carry already, what they get]: a quarter, at most 500, at most what fits (400)
	for q in [[1000, 0, 250], [8000, 0, 400], [1000, 390, 10], [1000, 400, 0]]:
		var w := Down._guest()
		var s = w[0]
		var land: Vector2i = NC._land(s, w[1], 60)
		s.add_player("Third", "Free Folk", 2, NC._land(s, w[1], 200))   # a town falls for good only where another one stands
		Down._hard(s)
		Down._open(s, [0])
		t.check(Drops.land(s, 1, 0, [Down._made(12)], land) == "", "%s: they land" % [q])
		var c = s.players[0].colony
		for i in c.stock.size():
			c.stock[i] = 0
		c.stock[0] = int(q[0])
		var row: Dictionary = s.drops.rows[0]
		if int(q[1]) > 0:
			row["goods"] = [[0, int(q[1])]]
		s.events.clear()
		s.event_to.clear()
		t.check(s.relations.building_lost(1, 0, false, false, 0, s.tick) and s.relations.killer(0) == 1, "%s: the town falls to them" % [q])
		s._rel_restarts()
		var got: int = Manifest.goods_in(row) - int(q[1])
		var said: Array = s.events.filter(func(e): return String(e).contains("from the fallen colony of"))
		print("SPACETIDY a town with %d falls to men who carry %d: they get %d, told %s" % [q[0], q[1], got, said])
		t.check(got == int(q[2]), "%s: they get %d" % [q, got])
		t.check(said.size() == (1 if int(q[2]) > 0 else 0), "%s: told %s" % [q, said])
		if not said.is_empty():
			t.check(int(s.event_to[s.events.find(said[0])]) == 1 and String(said[0]).contains(" %d goods" % int(q[2])), "%s: he alone, the true number" % [q])
		Down._trip(t, s, "a fallen town, %s" % [q])
