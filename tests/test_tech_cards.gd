extends RefCounted
## v0.2.10 hotfix (lane hot-navy): the Research screen has a card, with its text, for every node the rules list. In
## v0.2.8 and v0.2.9 Naval yards, Heavy shipbuilding and Radar and AA had none, so nobody could research warships,
## warplanes or their defences. The two tests are lane play-fix's (tests/test_play_fix.gd), unchanged.

const GameTheme = preload("res://ui/game_theme.gd")

const SIZES := [Vector2i(1280, 720), Vector2i(1920, 1080)]

## Every node the rules list has a card text (the navy rows had none: a script error each time the tree opened).
func test_tech_cards_know_every_node(t) -> void:
	var TS = load("res://ui/tech_screen.gd")
	var Tech = load("res://sim/tech.gd")
	for n in Tech.NODES + Tech.JOBS_NODES + Tech.TRANSPORT_NODES + Tech.NAVY_NODES:
		t.check(String(TS._node(n.id).get("desc", "")) != "", "%s has its text" % n.id)

## The real Research screen has a card for every node the rules list, with the jobs system off and on: a node without
## a card can never be researched (Naval yards, Heavy shipbuilding and Radar had none in a world without jobs).
func scene_test_tech_screen_has_every_card(t) -> void:
	var keep: int = GameTheme.ui_scale
	for vp: Vector2i in SIZES:
		var s = load("res://sim/sim.gd").new()
		s.new_game(4242)
		var sv := SubViewport.new()
		sv.size = vp
		t.root.add_child(sv)
		var ts = load("res://ui/tech_screen.gd").new()
		sv.add_child(ts)
		for sc in ts.find_children("ThemeScaler", "", true, false):
			sc._check()
		var tech = s.colony.tech
		t.check(not tech.jobs_on, "a new game starts with jobs off")
		ts.open(s)
		_every_card(t, ts, tech, "%s jobs off" % vp)
		tech.jobs_switch_on()
		ts.refresh(s)
		_every_card(t, ts, tech, "%s jobs on" % vp)
		sv.queue_free()
	GameTheme.ui_scale = keep

func _every_card(t, ts, tech, what: String) -> void:
	var places := {}
	for n in tech.nodes():
		var card = ts.root.find_child("Card_" + String(n.id), true, false)
		t.check(card is Button and card.is_visible_in_tree(), "%s: %s has a card" % [what, n.id])
		var at = ts.layout.get(n.id)
		t.check(at != null and not places.has(at), "%s: %s has its own place (%s)" % [what, n.id, at])
		places[at] = n.id
	t.check(ts.cards.size() == tech.nodes().size(), "%s: %d cards for %d nodes" % [what, ts.cards.size(), tech.nodes().size()])
