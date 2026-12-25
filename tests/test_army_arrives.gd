extends RefCounted
## map-1222 rows 23 + 24, with the real main and the real buttons: the card that says whose army stands at my town and
## its Show button, the Raids tab's "Make peace" button up to the offer in the sim, and the raid news that names the
## bandits' camp.

const Defs = preload("res://sim/defs.gd")
const AD = preload("res://sim/army/army_defs.gd")
const CivWar = preload("res://sim/civs/civ_war.gd")
const Diplo = preload("res://sim/civs/diplo.gd")
const RaidWords = preload("res://sim/army/raid_words.gd")
const ArmyScreen = preload("res://ui/army_screen.gd")
const TW = preload("res://tests/test_civ_war.gd")
const TCV = preload("res://tests/test_citizen_view.gd")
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
	var at: String = TCV._tmp(t) + "army_arrives_" + dir + "/"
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

static func _press(t, b, what: String) -> void:
	var ok: bool = b != null and b.is_visible_in_tree() and not b.disabled
	t.check(ok, "%s can be pressed" % what)
	if ok:
		b.pressed.emit()

func scene_test_army_arrives_banner(t) -> void:
	var w := TW._world(t)
	var s = w[0]
	var cid: int = w[1]
	if s == null:
		return
	var m = _main(t, s, "banner")
	var box = m.hud.army_banner
	box._process(1.0)
	t.check(not box.visible, "nobody here: no card")
	TW._anger(s, cid)
	t.check(TW._go(t, s, s.tick + 12 * DAY, cid, St.MARCH), "they march")
	box._process(1.0)
	t.check(not box.visible, "on the road: no card yet")
	t.check(TW._go(t, s, s.tick + 6 * DAY, cid, St.HERE), "they are here")
	box._process(1.0)
	t.check(box.visible, "here: the card is up (screens off %s, open %s, menu %s, card %s)" % [m.hud._status_off, m.hud.open_screen_rects(), m.hud.menu_open(), box.get_combined_minimum_size()])
	t.check(Rect2(0, 0, 1280, 720).encloses(box.get_global_rect()), "on the screen: %s" % box.get_global_rect())
	var h: Dictionary = s.civ_war.host_info(cid)
	var nm: String = s.players[0].trade.civ_name(s, cid)
	var row = box.col.get_child(0) if box.col.get_child_count() > 0 else null
	t.check(row != null and box.col.get_child_count() == 1, "one row for one army")
	if row == null:
		_done(m)
		return
	var n := int(h.soldiers)
	var text: String = row.get_node("Words").text
	var away := Defs.tile_dist(box.spot(s, h), s.colony.home)
	var where := "is here" if away <= box.TOWN_TILES else "is %d tiles away" % away
	t.check(text == "%s's army %s: %d soldier%s" % [nm, where, n, "" if n == 1 else "s"], "'%s'" % text)
	t.check(not text.contains("andit"), "not the bandits")
	# Show moves the camera to a living soldier of theirs
	_press(t, row.get_node("Show"), "Show")
	var at: Vector2i = box.spot(s, h)
	var near := false
	for u in int(s.army.n):
		if int(s.army.state[u]) != AD.St.FREE and int(s.army.faction[u]) == AD.Faction.CIV_FIRST + cid:
			near = near or Vector2i(int(s.army.x[u]) / AD.SUB, int(s.army.y[u]) / AD.SUB) == at
	t.check(near, "it points at one of their soldiers (%s)" % at)
	t.check(m.command.active, "the camera is off the hero")
	var off: float = absf(fposmod(m.command._cx - at.x * Defs.TILE_PX + Defs.WORLD_W * Defs.TILE_PX * 0.5, Defs.WORLD_W * Defs.TILE_PX) - Defs.WORLD_W * Defs.TILE_PX * 0.5)
	t.check(off <= 64.0 and absf(m.command._cy - at.y * Defs.TILE_PX) <= 400.0, "the camera is there (%d, %d px off)" % [off, m.command._cy - at.y * Defs.TILE_PX])
	# another player has no card for an army that is not his
	t.check(box.here(s, 1).is_empty(), "only for the town it stands at")
	# a stranger's army has no name yet
	s.players[0].trade.met.erase(cid)
	t.check(box.words(s, 0, h).begins_with("A distant nation's army is "), "unmet: '%s'" % box.words(s, 0, h))
	s.players[0].trade.meet(s, cid, "test")
	# small-9: under a full screen it waited, so he read on while they stood at his town. Now it stays up there.
	box._process(1.0)
	var own: Rect2 = box.get_global_rect()
	m.army_screen.open(s)
	box._process(1.0)
	t.check(box.is_visible_in_tree(), "it stays up over the Army screen")
	t.check(m.hud._layer_of(box) > m.hud._layer_of(m.army_screen.panel), "above the screen: layer %d, the screen %d" % [m.hud._layer_of(box), m.hud._layer_of(m.army_screen.panel)])
	_press(t, box.find_child("Show", true, false), "Show, over the Army screen")
	t.check(not m.army_screen.is_open(), "Show shuts the Army screen")
	box._process(1.0)
	t.check(box.is_visible_in_tree() and box.get_global_rect() == own, "the screen shut, it is back at %s: %s" % [own, box.get_global_rect()])
	m.army_screen.open(s)
	box._process(1.0)
	m.army_screen.close()
	box._process(1.0)
	t.check(box.is_visible_in_tree() and box.get_global_rect() == own, "the screen closed by hand, it is back at %s: %s" % [own, box.get_global_rect()])
	t.check(TW._go(t, s, s.tick + 6 * DAY, cid, St.HOME), "they go home")
	box._process(1.0)
	t.check(not box.visible, "gone: no card")
	_done(m)

func scene_test_army_arrives_make_peace(t) -> void:
	var w := TW._world(t)
	var s = w[0]
	var cid: int = w[1]
	if s == null:
		return
	TW._anger(s, cid)
	t.check(TW._go(t, s, s.tick + 12 * DAY, cid, St.MUSTER), "they arm")
	var m = _main(t, s, "peace")
	m.army_screen.open(s)
	m.army_screen.show_tab(ArmyScreen.T_RAIDS)
	var row = m.army_screen.body.find_child("Host_%d" % cid, true, false)
	t.check(row != null, "a row for them")
	if row == null:
		_done(m)
		return
	_press(t, row.find_child("MakePeace", true, false), "Make peace")
	t.check(not m.army_screen.is_open(), "the Army screen makes room")
	var desk = m.civ_desk
	t.check(desk != null and desk.is_open() and desk.civs.cid == cid, "the desk is open at them")
	if desk == null:
		_done(m)
		return
	var form = desk.civs.form
	t.check(form.is_open() and form.box.is_visible_in_tree(), "the letter is open")
	t.check(form.terms.size() == 1 and String(form.terms[0].k) == Diplo.KINDS[Diplo.PEACE], "it offers peace and nothing else: %s" % [form.terms])
	t.check(int(form.days) == Diplo.PEACE_DAYS, "for %d days" % int(form.days))
	t.check(form.refusal() == "", "the sim takes it: '%s'" % form.refusal())
	_press(t, form.send_btn, "Send")
	for i in 3:
		s.step()
	var got: Array = s.diplo.papers_of(0, "", cid)
	t.check(not got.is_empty() and Diplo.term_dict(got[-1].terms[0]).k == Diplo.KINDS[Diplo.PEACE], "the offer is in the sim: %s" % [got])
	# a civilization we never met cannot be written to
	s.players[0].trade.met.erase(cid)
	m.army_screen.open(s)
	m.army_screen.show_tab(ArmyScreen.T_RAIDS)
	row = m.army_screen.body.find_child("Host_%d" % cid, true, false)
	t.check(row == null or row.find_child("MakePeace", true, false) == null, "not met: no button")
	_done(m)

## The compass word is the Raids tab's, everywhere and over the seam, and the line reads as a sentence.
func test_army_arrives_camp_words(t) -> void:
	var bad := 0
	for y in range(-40, 41, 3):
		for x in range(-40, 41, 3):
			var a := [posmod(5 + x, Defs.WORLD_W), 100 + y]
			if RaidWords.way(a, [5, 100]) != ArmyScreen._compass(a, [5, 100]):
				bad += 1
	t.check(bad == 0, "same words as the Raids tab (%d differ)" % bad)
	var line := RaidWords.carried({"from": [130, 80], "target": [100, 110]}, 40, "goods")
	t.check(line == "Bandits from the camp in the north-east carried off 40 goods.", "'%s'" % line)
