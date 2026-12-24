extends RefCounted
## SPACE: the card about armies at my town (ui/army_banner.gd) with two planets awake, through the real main and its real
## Show button, both ways round: the town in danger is on the planet I am not looking at. And a planet where I have no
## town: the hero card and the cancel key read no town that is not there.

const Defs = preload("res://sim/defs.gd")
const CivWar = preload("res://sim/civs/civ_war.gd")
const Contract = preload("res://ui/contract.gd")
const Banner = preload("res://ui/army_banner.gd")
const TU = preload("res://tests/test_universe.gd")
const TW = preload("res://tests/test_civ_war.gd")
const TCV = preload("res://tests/test_citizen_view.gd")
const Det = preload("res://tests/test_lockstep_det.gd")
const GameTheme = preload("res://ui/game_theme.gd")
const St = CivWar.St
const DAY := Defs.DAY_TICKS

var _keep := 1

func _done(m) -> void:
	m.get_parent().queue_free()
	GameTheme.ui_scale = _keep

func _main(t, s, dir: String):
	var m = load("res://game/main.gd").new()
	m.show_title = false
	var at: String = TCV._tmp(t) + "space_banner_" + dir + "/"
	m.save_dir = at + "saves/"
	m.worlds_dir = at + "worlds/"
	var sv := SubViewport.new()               # the smallest window the game is made for
	sv.size = Vector2i(1280, 720)
	t.root.add_child(sv)
	sv.add_child(m)
	_keep = GameTheme.ui_scale
	for sc in m.find_children("ThemeScaler", "", true, false):
		sc._check()
	m.quick_path = m.save_dir + "quick.json"
	m._attach(s)
	m._process(0.016)
	return m

## [a world with an army standing at player 0's town, the civilization's id], or [null, -1].
func _besieged(t) -> Array:
	var w := TW._world(t)
	if w[0] == null:
		return w
	TW._anger(w[0], w[1])
	var ok: bool = TW._go(t, w[0], w[0].tick + 12 * DAY, w[1], St.MARCH) and TW._go(t, w[0], w[0].tick + 6 * DAY, w[1], St.HERE)
	t.check(ok, "an army stands at the town")
	return w if ok else [null, -1]

static func _line(box) -> String:
	return box.col.get_child(0).get_node("Words").text if box.col.get_child_count() == 1 else "%d rows" % box.col.get_child_count()

## The card while I look at another planet than `at`, then its Show button.
func _far(t, m, at: int, cid: int) -> void:
	var box = m.hud.army_banner
	var s = m.uni.bodies[at]
	var was := TU._text(m.uni)
	box._process(1.0)
	var h: Dictionary = s.civ_war.host_info(cid)
	var n := int(h.soldiers)
	var off := Defs.tile_dist(Banner.spot(s, h), s.colony.home)
	var how := "is near your town" if off <= Banner.TOWN_TILES else "is %d tiles away" % off
	var want := "%s's army %s on %s: %d soldier%s" % [s.players[0].trade.civ_name(s, cid), how, m.uni.body_name(at), n, "" if n == 1 else "s"]
	t.check(m.sim != s, "I look at another planet")
	t.check(box.visible and _line(box) == want, "'%s', want '%s'" % [_line(box), want])
	var home: Vector2i = s.colony.home            # the same army at the town, then one tile too far to be there
	for far: int in [Banner.TOWN_TILES, Banner.TOWN_TILES + 1]:
		s.colony.home = Banner.spot(s, h) + Vector2i(far, 0)
		var said := Banner.words_far(s, 0, h, "Mars")
		t.check(said.contains("'s army is near your town on Mars: " if far == Banner.TOWN_TILES else "'s army is %d tiles away on Mars: " % far), "Home %d tiles off: '%s'" % [far, said])
	s.colony.home = home
	t.check(Rect2(0, 0, 1280, 720).encloses(box.get_global_rect()), "on the screen: %s" % box.get_global_rect())
	t.check(TU._text(m.uni) == was, "the card changes no world")
	var goals := Control.new()                # the goal cards' column, as tall as the window leaves it
	goals.add_to_group(&"banner_dodge")
	m.hud.root.add_child(goals)
	goals.position = Vector2(12, 90)
	goals.size = Vector2(350, 540)
	box._process(1.0)
	t.check(not box.get_global_rect().intersects(goals.get_global_rect()), "off the goal cards: %s" % box.get_global_rect())
	t.check(box.get_global_rect().position.y < 200.0 and box.size.y >= box.get_combined_minimum_size().y, "and still at the top, all of its words inside: %s" % box.get_global_rect())
	m.hud.root.remove_child(goals)
	goals.free()
	box._process(1.0)
	box.me_fn = func(): return 5
	box._process(1.0)
	t.check(not box.visible, "nobody else's card")
	box.me_fn = func(): return m.me
	box._process(1.0)
	if box.col.get_child_count() != 1:
		return
	var b: Button = box.col.get_child(0).get_node("Show")
	t.check(b.is_visible_in_tree() and not b.disabled, "Show can be pressed")
	b.pressed.emit()
	t.check(m.sim == s, "Show turns the screen to %s" % m.uni.body_name(at))
	var spot := Banner.spot(s, s.civ_war.host_info(cid))
	var miss: float = absf(fposmod(m.command._cx - spot.x * Defs.TILE_PX + Defs.WORLD_W * Defs.TILE_PX * 0.5, Defs.WORLD_W * Defs.TILE_PX) - Defs.WORLD_W * Defs.TILE_PX * 0.5)
	t.check(m.command.active and miss <= Defs.TILE_PX and absf(m.command._cy - spot.y * Defs.TILE_PX) <= Defs.TILE_PX, "the view goes to the army at %s (%d, %d)" % [spot, m.command._cx / Defs.TILE_PX, m.command._cy / Defs.TILE_PX])
	box._process(1.0)
	t.check(_line(box) == Banner.words(s, 0, s.civ_war.host_info(cid)) and not _line(box).contains(" on "), "there now, no planet in it: '%s'" % _line(box))

## My town at home is in danger while I look at a planet where I have no town.
func scene_test_banner_home_in_danger(t) -> void:
	var w := _besieged(t)
	if w[0] == null:
		return
	var m = _main(t, w[0], "home")
	var box = m.hud.army_banner
	box._process(1.0)
	t.check(_line(box) == Banner.words(w[0], 0, w[0].civ_war.host_info(w[1])), "one planet: '%s'" % _line(box))
	m.uni.add_body(1, TU._planet())
	m.show_body(1)
	m._process(0.016)
	t.check(m.space_ui.view.body() == 1 and m.my_colony() == null, "no town of mine here")
	# the hero card runs to its last lines, and the cancel key and its button ask nobody for anything
	var hp: ProgressBar = m.hud_survival.hp_bar
	hp.value = 1 if Contract.hero_hp(m.sim) != 1 else 2
	m.hud_survival.banner.visible = true      # the line about my home's storage, from before I looked away
	m.hud_survival.refresh(m.sim)
	t.check(int(hp.value) == Contract.hero_hp(m.sim), "the hero card is drawn to the end: %d" % int(hp.value))
	t.check(not m.hud_survival.banner.visible, "no line about the goods of a town I do not have here")
	var q: int = m.sim._queue.size() + m.uni.home._queue.size()
	m.selected_id = 1
	m.request_cancel_selected()
	t.check(m.sim._queue.size() + m.uni.home._queue.size() == q, "cancel sends nothing")
	m.selected_id = 0
	t.check(m.hud_survival.hp_hidden and m.hud_colony.pack_hidden, "my hero is not here: his bars are put away")
	_far(t, m, 0, w[1])
	m._process(0.016)
	t.check(not m.hero_away() and not m.hud_survival.hp_hidden and not m.hud_colony.pack_hidden, "back where he stands his bars come back")
	_done(m)

## The other way round: I look at home, the army is at my town on the second planet.
func scene_test_banner_away_in_danger(t) -> void:
	var w := _besieged(t)
	if w[0] == null:
		return
	var m = _main(t, Det._town(4242), "away")
	m.uni.add_body(1, w[0])
	m._process(0.016)
	_far(t, m, 1, w[1])
	_done(m)
