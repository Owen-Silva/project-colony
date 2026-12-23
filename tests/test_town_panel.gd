extends RefCounted
## The two cards of a town you took (lane war-l6, ui/town_panel.gd) and its rows in Army > Raids. The real buttons are
## pressed, the commands go through the sim's own queue, and every word is held against sim/civs/held_towns.gd.

const Defs = preload("res://sim/defs.gd")
const AD = preload("res://sim/army/army_defs.gd")
const Held = preload("res://sim/civs/held_towns.gd")
const Panel_ = preload("res://ui/town_panel.gd")
const ArmyScreen = preload("res://ui/army_screen.gd")
const BorderLayer = preload("res://game/border_layer.gd")
const MeView = preload("res://game/me_view.gd")
const TF = preload("res://tests/test_town_fight.gd")
const TH = preload("res://tests/test_held_towns.gd")

static func _panel(t, s, me := 0):
	var p = Panel_.new()
	t.root.add_child(p)
	p.setup(s, me)
	p.command.connect(func(c: Dictionary):
		c["tick"] = s.tick
		s.enqueue(c)
		s.apply_due())
	return p

static func _at(p, nm: String):
	return p.card.find_child(nm, true, false)

static func _text(p, nm: String) -> String:
	var l = _at(p, nm)
	return "<no %s>" % nm if l == null else String(l.text)

static func _press(t, p, nm: String) -> void:
	var b = _at(p, nm)
	var fit: bool = b != null and b.is_visible_in_tree() and not b.disabled
	t.check(fit, "%s can be pressed" % nm)
	if fit:
		b.pressed.emit()

static func _wait(p) -> void:
	p._process(1.0)

func scene_test_the_paper(t) -> void:
	var w := TH._fallen(t, 1)
	var s = w[0]
	if s == null:
		return
	var cid: int = w[1]
	var sid: int = w[2]
	var h: int = s.state_hash()
	var p = _panel(t, s)
	_wait(p)
	t.check(p.is_open() and p.paper and p.sid == sid, "the paper comes by itself")
	t.check(p.title.text == "You took %s" % s.civs.sets[sid].name, p.title.text)
	var pre: Dictionary = s.held_towns.preview(sid)
	t.check(_text(p, "KeepText").begins_with("%d people " % pre.people), _text(p, "KeepText"))
	t.check(_text(p, "KeepNeed").begins_with("Leave %d soldier" % pre.need), _text(p, "KeepNeed"))
	for e in [["LootCost", -Held.LOOT_HIT if int(s.held_towns.asks[sid].loot) != 0 else 0], ["KeepCost", -Held.KEEP_HIT]]:
		for c in Held.word_cost(s, 0, cid, e[1]):
			if int(c[0]) == cid and int(c[1]) != int(c[2]):
				t.check(_text(p, e[0]).contains("%d to %d" % [c[1], c[2]]), "%s says what the sim takes %s: %s" % [e[0], c, _text(p, e[0])])
	t.check(_text(p, "LootText").contains("Once loot reaches home, you have chosen to leave.") == (int(s.held_towns.asks[sid].loot) != 0), _text(p, "LootText"))
	t.check(_text(p, "Left").contains("Choose within ") and _text(p, "KeepWhy").begins_with("<no"), _text(p, "Left"))
	_press(t, p, "TownLater")
	_wait(p)
	t.check(not p.is_open(), "put away it stays away")
	t.check(p.open(sid) and p.paper, "and comes back when he asks")
	t.check(p.town_at(TH_tile(s, sid)) == sid, "a click on a house finds it")
	var other = _panel(t, s, 1)
	_wait(other)
	t.check(not other.is_open() and not other.open(sid), "it is nobody else's paper")
	other.queue_free()
	t.check(s.state_hash() == h, "looking changes nothing")
	# Loot, in a copy.
	var b = TF._copy(s)
	var q = _panel(t, b)
	_wait(q)
	_press(t, q, "TownLoot")
	t.check(not b.held_towns.has_state(), "looted and left")
	_wait(q)
	t.check(not q.is_open(), "the paper is gone")
	q.queue_free()
	# Keep.
	var st: int = s.diplo.standing(cid, 0, s)
	_press(t, p, "TownKeep")
	t.check(s.held_towns.holder(sid) == 0, "kept")
	t.check(s.diplo.standing(cid, 0, s) == maxi(st - Held.KEEP_HIT, -100), "for %d: %d, was %d" % [Held.KEEP_HIT, s.diplo.standing(cid, 0, s), st])
	_wait(p)
	t.check(p.is_open() and not p.paper, "the paper turns into the town's panel")
	p.queue_free()

static func TH_tile(s, sid: int) -> Vector2i:
	var b: Array = s.civs.layout(sid).buildings[0]
	return Vector2i(posmod(int(b[1]), Defs.WORLD_W), int(b[2]))

func scene_test_the_panel(t) -> void:
	var w := TH._fallen(t, 1)
	var s = w[0]
	if s == null:
		return
	var cid: int = w[1]
	var sid: int = w[2]
	TH._do(s, "keep", sid)
	var r: Dictionary = s.held_towns.rows[sid]
	var h: int = s.state_hash()
	var p = _panel(t, s)
	_wait(p)
	t.check(not p.is_open(), "the panel never opens by itself")
	t.check(p.open(sid), "it opens")
	var f: Dictionary = s.held_towns.info(s, sid)
	t.check(int(f.people) == s.held_towns.people(r) and _text(p, "TownWhose").contains(" %d people" % f.people), _text(p, "TownWhose"))
	t.check(_text(p, "TownMood") == "Mood: %s" % Held.unrest_word(int(r.unrest)) and int(_at(p, "TownUnrest").value) == int(r.unrest), _text(p, "TownMood"))
	t.check(_text(p, "TownMen").begins_with("Soldiers there: %d. Needed: %d." % [f.men, f.need]), _text(p, "TownMen"))
	t.check(s.state_hash() == h, "looking changes nothing")
	for i in [0, 2, 1]:
		_press(t, p, "Tax%d" % i)
		_wait(p)
		t.check(int(r.tax) == i and _at(p, "Tax%d" % i).button_pressed and not _at(p, "Tax%d" % ((i + 1) % 3)).button_pressed, "tax %d: %d" % [i, r.tax])
	r.unrest = 1000
	r.warn = 1
	_wait(p)
	t.check(_text(p, "TownNews").contains("rise in less than a day") and int(_at(p, "TownUnrest").value) == 1000, "the warning: %s" % _text(p, "TownNews"))
	# Army > Raids has it too, and its button opens this card.
	var scr = ArmyScreen.new()
	t.root.add_child(scr)
	scr.open(s)
	scr.show_tab(ArmyScreen.T_RAIDS)
	var row = scr.root.find_child("Town_%d" % sid, true, false)
	t.check(row != null, "a row in Raids")
	if row != null:
		var line := String(row.find_child("TownLine", true, false).text)
		f = s.held_towns.info(s, sid)
		t.check(line.begins_with(String(f.town)) and line.contains("%d soldier%s there, %d needed." % [f.men, "" if int(f.men) == 1 else "s", f.need]) and line.contains("rise in less than a day"), line)
		var got := []
		scr.show_town.connect(func(x: int): got.append(x))
		row.find_child("TownShow", true, false).pressed.emit()
		t.check(got == [sid], "Show asks for the card: %s" % [got])
	scr.queue_free()
	# He went away while they fought: they come back to it, and he can not give the town away before.
	r.warn = Held.AGAIN
	r.clock = 30
	_wait(p)
	t.check(_text(p, "TownNews").contains("rise again in less than a quarter of a day") and _at(p, "TownBack").disabled, "an owed rising: %s" % _text(p, "TownNews"))
	t.check(ArmyScreen.town_rows(s, 0)[0].text.contains("rise again in less than a quarter of a day"), "in Raids too: %s" % [ArmyScreen.town_rows(s, 0)])
	r.clock = 0
	r.warn = 1
	_wait(p)
	# Somebody else looks at it.
	var other = _panel(t, s, 1)
	t.check(other.open(sid) and _text(other, "TownWhy") == "You can't take a town that another player holds.", _text(other, "TownWhy"))
	t.check(_text(other, "TownBack").begins_with("<no") and _text(other, "TownMood").begins_with("<no") and _text(other, "Tax0").begins_with("<no"), "and has no buttons for it")
	other.queue_free()
	t.check(BorderLayer.site_color(s, sid) == MeView.color(s, 0), "its ground has my colour")
	# Give it back: two presses.
	r.warn = 0
	r.unrest = 600
	_wait(p)
	_press(t, p, "TownBack")
	t.check(s.held_towns.holder(sid) == 0, "one press only asks")
	_press(t, p, "TownBack")
	t.check(s.held_towns.holder(sid) == -1 and s.civs.civs[cid].settlements.has(sid), "the second gives it back")
	_wait(p)
	t.check(not p.is_open(), "and the card goes")
	p.queue_free()

## Another player: no choice, no keeping, no storming a held town, no order about it.
func test_other_players(t) -> void:
	var w := TH._fallen(t, 1)
	var s = w[0]
	if s == null:
		return
	var sid: int = w[2]
	s.add_player("Two", "Twos", 1)
	var h: int = s.state_hash()
	for op in ["keep", "loot"]:
		TH._do(s, op, sid, 0, 1)
	t.check(s.state_hash() == h, "the choice is not his")
	TH._do(s, "keep", sid)
	h = s.state_hash()
	for op in ["tax", "back", "keep", "loot"]:
		TH._do(s, op, sid, 1, 1)
	t.check(s.state_hash() == h and s.held_towns.holder(sid) == 0, "nor is the town")
	t.check(TF._troops(s, 24, w[4][0], w[4][1], 1).size() > 0, "his soldiers stand in it")
	TF._steps(s, 120)
	t.check(s.held_towns.holder(sid) == 0 and not s.town_fight.fighting(sid), "no fight for it")
	var site := Vector2i(int(s.civs.sets[sid].x), int(s.civs.sets[sid].y))
	preload("res://tests/test_worldview.gd")._hero_to(s, site.x, site.y)
	var bl = BorderLayer.new()
	t.check(bl.land_text(s, 0, site) == "Land of the town you took", "the ground says whose it is: '%s'" % bl.land_text(s, 0, site))
	TH._do(s, "back", sid)
	t.check(bl.land_text(s, 0, site).ends_with(" territory"), "and theirs again: '%s'" % bl.land_text(s, 0, site))
	bl.free()
