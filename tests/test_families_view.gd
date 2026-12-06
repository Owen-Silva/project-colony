extends RefCounted
## Lane families, view side: the child and elder looks (game/art/family_art.gd), colony_view dressing a
## colonist by its life stage (a.ls), and the Families card (ui/families_panel.gd) against a real Sim.

const Art = preload("res://game/art/art.gd")
const Sim = preload("res://sim/sim.gd")
const Families = preload("res://sim/families.gd")
const ColonyView = preload("res://game/colony_view.gd")
const FamilyArt = preload("res://game/art/family_art.gd")
const FamiliesPanel = preload("res://ui/families_panel.gd")

const ANIMS := ["idle", "walk", "chop", "carry"]

func test_family_art_builds_child_and_elder(t) -> void:
	var art = Art.get_set()
	for kind in ["child", "elder"]:
		for an in ANIMS:
			t.check(art.has("%s/%s" % [kind, an]), "%s/%s is not drawn" % [kind, an])
	if not art.has("child/idle") or not art.has("elder/idle"):
		return
	t.check(art.tex("child/idle") != null and art.regions.has("child/idle#0"), "child frames are not in the atlas")
	var adult: Rect2i = art.images["colonist/idle#0"].get_used_rect()
	var kid: Rect2i = art.images["child/idle#0"].get_used_rect()
	var old: Rect2i = art.images["elder/idle#0"].get_used_rect()
	var hr := float(kid.size.y) / adult.size.y
	var wr := float(kid.size.x) / adult.size.x
	t.check(hr > 0.55 and hr < 0.8, "child is %d px tall vs the adult's %d (%.2f, want about 2/3)" % [kid.size.y, adult.size.y, hr])
	t.check(wr < 0.85, "child is %d px wide vs the adult's %d" % [kid.size.x, adult.size.x])
	t.check(old.size.y >= adult.size.y - 3, "elder (%d px) should stand about as tall as an adult (%d)" % [old.size.y, adult.size.y])
	# elders walk at the sim's 75 %: the walk anim plays at 75 % of the colonist's speed
	var want: float = art.anims["colonist/walk"]["fps"] * Families.ELDER_WALK_PCT / 100.0
	t.check(is_equal_approx(art.anims["elder/walk"]["fps"], want),
		"elder walk fps %.2f, want %.2f" % [art.anims["elder/walk"]["fps"], want])
	# white hair: the elder head has light grey-white pixels where the colonist has brown hair
	t.check(_count(art.images["elder/idle#0"], FamilyArt.WHITE_HAIR) > 20, "elder has no white hair")
	t.check(_count(art.images["colonist/idle#0"], FamilyArt.WHITE_HAIR) == 0, "colonist has elder hair colours")

func test_colony_view_dresses_by_life_stage(t) -> void:
	var s = Sim.new()
	s.new_game(20261205)
	var cv = ColonyView.new()
	cv.sim = s
	cv.ysort = Node2D.new()
	cv.shadows = Node2D.new()
	var a: Dictionary = s.colony.agents[0]
	a["ls"] = Families.CHILD
	cv._update_agent(a)
	var n: AnimatedSprite2D = cv._ags[a.id].n
	t.check(n.get_meta("kind", "") == "child", "a child colonist got the %s look" % n.get_meta("kind", ""))
	t.check(n.offset.y == -float(cv.art.origin("child/idle").y), "child foot point offset %s" % n.offset)
	t.check(n.sprite_frames.has_animation(&"walk"), "child sprite has no walk")
	a["ls"] = Families.ELDER
	cv._update_agent(a)
	t.check(n.get_meta("kind", "") == "elder", "an elder got the %s look" % n.get_meta("kind", ""))
	a["ls"] = Families.ADULT
	cv._update_agent(a)
	t.check(n.get_meta("kind", "") == "colonist", "a grown-up got the %s look" % n.get_meta("kind", ""))
	t.check(n.offset.y == -float(cv.art.origin("colonist/idle").y), "adult foot point offset %s" % n.offset)
	cv.ysort.free()
	cv.shadows.free()
	cv.free()

func test_families_panel_bands_and_policy_lever(t) -> void:
	var s = Sim.new()
	s.new_game(4242)
	var ag: Array = s.colony.agents
	t.check(ag.size() >= 3, "need 3 colonists, have %d" % ag.size())
	if ag.size() < 3:
		return
	ag[0]["ls"] = Families.CHILD
	ag[1]["ls"] = Families.ELDER
	var p = FamiliesPanel.new()
	p.setup(s)
	var b: Dictionary = s.families.bands(s.colony)
	for k in ["children", "adults", "elders"]:
		var l: Label = p.find_child("Band_" + k, true, false)
		t.check(l != null and l.text == str(b[k]), "band %s shows %s, sim says %d" % [k, l.text if l else "<none>", b[k]])
	t.check(b.children == 1 and b.elders == 1 and b.adults == ag.size() - 2, "bands %s" % b)
	var pull: Label = p.find_child("Pull", true, false)
	var words := Families.pull_words(s.families.pull_score())
	t.check(pull != null and pull.text == "People want to move here: " + words, "pull line: %s" % (pull.text if pull else "<none>"))
	t.check(p.shown_policy() == s.families.policy, "lever shows %s, sim policy %s" % [p.shown_policy(), s.families.policy])
	var btn: Button = p.find_child("Policy_limited", true, false)
	t.check(btn != null, "no Limited button")
	if btn != null:
		btn.pressed.emit()
		s.step()
		p.refresh(s)
		t.check(s.families.policy == "limited", "after pressing Limited and a step the policy is %s" % s.families.policy)
		t.check(p.shown_policy() == "limited", "lever highlights %s" % p.shown_policy())
	p.free()
	# older code without sim.families: the card says so instead of erroring
	var q = FamiliesPanel.new()
	q.setup(RefCounted.new())
	q.refresh(null)
	t.check(q.find_child("Band_children", true, false) != null and not q._body.visible and q._none.visible,
		"without family data the card should hide its rows and say so")
	q.free()

static func _count(im: Image, ramp: Array) -> int:
	var n := 0
	var r := im.get_used_rect()
	for y in range(r.position.y, r.end.y):
		for x in range(r.position.x, r.end.x):
			var c := im.get_pixel(x, y)
			if c.a > 0.5:
				for k in ramp:
					if c.is_equal_approx(k):
						n += 1
						break
	return n
