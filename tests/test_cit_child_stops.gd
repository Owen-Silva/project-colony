extends RefCounted
## Lane births C: the Families card says what stops most couples from having a child, and the overview how many free beds
## a newcomer can take. The count must be the births' own rule: for every home the card's answer is what the daily birth
## roll does there (nobody conceives in a stopped home, whatever the dice say). Auto-discovered.

const Defs = preload("res://sim/defs.gd")
const Families = preload("res://sim/families.gd")
const Levels = preload("res://sim/levels.gd")
const FamiliesPanel = preload("res://ui/families_panel.gd")
const Overview = preload("res://ui/overview.gd")
const GrowTest = preload("res://tests/test_cit_home_growth.gd")

func test_stop_words(t) -> void:
	for row in [[{}, ""], [{"room": 28, "food": 3}, "28 couples have no room for a child. Build houses."],
			[{"room": 1}, "1 couple has no room for a child. Build houses."], [{"home": 5, "room": 4}, "5 couples have no home. Build houses."],
			[{"food": 9, "room": 9}, "9 couples have no room for a child. Build houses."],
			[{"full": 28, "food": 3}, "28 couples live in a full home. A bigger home makes room for a child."],
			[{"full": 1}, "1 couple lives in a full home. A bigger home makes room for a child."],
			[{"food": 9, "full": 9}, "9 couples live in a full home. A bigger home makes room for a child."],
			[{"food": 2}, "2 couples wait for more food to have a child. Make more food."],
			[{"food": 1}, "1 couple waits for more food to have a child. Make more food."],
			[{"max": 30, "home": 2}, "No more children: 200 people is the most a town can have."]]:
		t.check(FamiliesPanel.stop_words(row[0]) == row[1], "%s: %s" % [row[0], FamiliesPanel.stop_words(row[0])])

## One family of four in a full shelter of its own; everybody else is made old, so it is the only couple.
func _one_couple() -> Array:
	var p: Array = GrowTest.new()._real()
	var c = p[0].colony
	for a in c.agents:
		if int(a.get("hh", 0)) != p[1]:
			a["ls"] = Families.ELDER
	c.hunger = 0
	c.stock[Defs.Res.FOOD] = 6000
	c.cit.pub[Defs.Res.FOOD] = 6000
	return p

## Does anybody conceive in 400 rolls each? (the roll reads the tick, so other ticks are other dice)
func _tries(c) -> bool:
	var f = c.families
	var tick0: int = c.tick
	var before: Array = f.pregnant.duplicate(true)
	var hit := false
	for k in 400:
		c.tick = tick0 + 100000 + k
		for a in c.agents:
			if int(a.get("ls", 0)) == 0:
				f._try_conceive(c, a)
		if f.pregnant.size() > before.size():
			hit = true
			break
	c.tick = tick0
	f.pregnant = before
	return hit

func test_stops_are_the_births_rule(t) -> void:
	for k in ["full", "", "food", "hunger", "home", "expecting"]:
		var p := _one_couple()
		var c = p[0].colony
		var b: Dictionary = c.building(p[2])
		if k != "full" and k != "home":              # a bed for a child: one of the two children leaves home
			for aid in c.cit.hh.members[p[1]]:
				var a: Dictionary = c.agent(aid)
				if int(a.ls) == Families.CHILD:
					c.move_bed(a, 0)
					break
		if k == "food":
			for r in Defs.FOOD_EAT_ORDER:
				c.stock[r] = 0
			c.meal_credit = 0
		if k == "hunger":
			c.hunger = 3
		if k == "home":
			b.done = false
		if k == "expecting":
			c.families.pregnant.append([p[0].tick + 99999999, p[2], int(c.cit.hh.members[p[1]][0])])
		var hash0: int = p[0].state_hash()
		var got: Dictionary = c.families.couples_stopped(c)
		t.check(p[0].state_hash() == hash0, "%s: counting changes nothing" % k)
		var want := {} if k in ["", "expecting"] else {("food" if k == "hunger" else k): 1}
		t.check(got == want, "%s: %s" % [k, got])
		t.check(_tries(c) == (k == ""), "%s: the births say the same" % k)

## A full home in a town with free beds needs a bigger home; a town with no free bed needs houses, whether the couple's own
## home has a bed left or not. Nobody conceives in any of the three.
func test_a_full_home_is_not_a_full_town(t) -> void:
	for row in [["full", true, false], ["room", true, true], ["room", false, true]]:
		var p := _one_couple()
		var c = p[0].colony
		var what := "own home %s, town %s" % ["full" if row[1] else "with a bed", "full" if row[2] else "with beds"]
		if not row[1]:
			for aid in c.cit.hh.members[p[1]]:
				if int(c.agent(aid).ls) == Families.CHILD:
					c.move_bed(c.agent(aid), 0)
					break
		var beds: int = c.housing_capacity() - c.population()
		t.check(beds > 0 and c.population() + beds < Defs.POP_MAX, "%s: %d beds free before (test setup)" % [what, beds])
		if row[2]:
			for k in beds:                          # babies on the way elsewhere take the town's last beds
				c.families.pregnant.append([p[0].tick + 99999999, 0, -1])
		var got: Dictionary = c.families.couples_stopped(c)
		t.check(got == {row[0]: 1}, "%s: %s" % [what, got])
		t.check(FamiliesPanel.stop_words(got) == ("1 couple lives in a full home. A bigger home makes room for a child." if row[0] == "full" \
			else "1 couple has no room for a child. Build houses."), "%s: the card says '%s'" % [what, FamiliesPanel.stop_words(got)])
		t.check(not _tries(c), "%s: the births say the same" % what)

func test_card_and_beds_once_a_day(t) -> void:
	var p := _one_couple()
	var s = p[0]
	var c = s.colony
	var card = FamiliesPanel.new()
	card.setup(s)
	var l: Label = card.find_child("NoChild", true, false)
	t.check(l != null and l.visible and l.text == "1 couple lives in a full home. A bigger home makes room for a child.", "the card says: %s" % (l.text if l else "<none>"))
	for k in 50:
		card.refresh(s)
	t.check(card.stop_counts == 1, "50 refreshes: counted %d times" % card.stop_counts)
	c.tick += Defs.DAY_TICKS
	card.refresh(s)
	t.check(card.stop_counts == 2, "the next day: counted %d times" % card.stop_counts)
	card.free()
	var ov = Overview.new()
	var text: String = ov._beds_text(c, c.population())
	t.check(text == "%d / %d,\n%d for newcomers" % [c.population(), c.housing_capacity(), c.cit_host.newcomer_beds()], "beds: %s" % text)
	ov.free()

## The overview's cards need no scroll at 720p with every good in stock: Beds on two lines, the longest sentence on the card.
func scene_test_card_fits_with_the_longest_sentence(t) -> void:
	var P = load("res://tests/test_polish_1210c.gd")
	var keep: int = P.GameTheme.ui_scale
	var s = P._s3_like_sim()
	for vp: Vector2i in P.SIZES:
		var sv: SubViewport = P._viewport(t, vp)
		var ov = Overview.new()
		sv.add_child(ov)
		P._scale(ov)
		ov.open(s)
		var fam = ov.panel.find_child("FamiliesPanel", true, false)
		fam.refresh(s)
		for words: String in ["", fam._stop.text, "128 couples have no room for a child. Build houses.",
				"128 couples live in a full home. A bigger home makes room for a child.", "128 couples wait for more food to have a child. Make more food."]:
			fam._stop.text = words
			fam._stop.visible = words != ""
			P._layout(ov.root)
			ov._fit()
			P._layout(ov.root)
			var want: float = ov._cards.get_combined_minimum_size().y
			var cols := []
			for c: Control in ov._cards.get_children():
				cols.append(int(c.get_combined_minimum_size().y))
			print("CARDFIT %s '%s' %d lines, columns %s high, the body shows %.0f" % [vp, words, fam._stop.get_line_count(), cols, ov.body.size.y])
			t.check(want <= ov.body.size.y + 0.5, "%s '%s': the cards need %.0f px, the body shows %.0f" % [vp, words, want, ov.body.size.y])
		ov.close()
		P._done(sv, keep)
