extends RefCounted
## Lane births-fix: what the second reviewer found in families, weddings and home growth, one test for each finding.
## Every test fails on the code before its repair for its own reason. Auto-discovered.

const Defs = preload("res://sim/defs.gd")
const DE = preload("res://sim/econ/defs_econ.gd")
const HostColony = preload("res://sim/citizens/host_colony.gd")
const HomeGrowth = preload("res://sim/citizens/home_growth.gd")
const Weddings = preload("res://sim/citizens/weddings.gd")
const Sim = preload("res://sim/sim.gd")
const Sandbox = preload("res://sim/sandbox.gd")
const Levels = preload("res://sim/levels.gd")
const FamiliesPanel = preload("res://ui/families_panel.gd")
const CW = preload("res://tests/test_crew_wage.gd")
const GrowTest = preload("res://tests/test_cit_home_growth.gd")
const WedTest = preload("res://tests/test_cit_weddings.gd")

# --- 7. An inherited workshop hires from the family that owns it now --------------------------------------------------

func test_heirs_own_people_first(t) -> void:
	var s = CW._town(43, true)
	var c = s.colony
	var h = c.cit_host
	h._firm_sync()
	var at := -1
	for i in h._fs_bid.size():
		var b = c.building(int(h._fs_bid[i]))
		h._fs_want[i] = 0                            # (every firm lets its people go, so there are enough to choose from)
		if b != null and b.done:
			h._firm_shed(int(b.id), int(b.workers))
			if at < 0 and int(b.get("own", 0)) > 0 and c.cit.hh.is_alive(int(b.own)):
				at = i
	t.check(at >= 0, "a family's workshop")
	if at < 0:
		return
	var bid: int = h._fs_bid[at]
	var was: int = int(c.building(bid).own)
	var first := 0
	var heir := 0
	for a in c.agents:
		if HostColony._firm_idle(a):
			var hid := int(a.get("hh", 0))
			if first == 0:
				first = hid
			elif hid > 0 and hid != first and hid != was:
				heir = hid                           # the last such family in the list
	t.check(heir > 0, "another family with somebody free")
	if heir == 0:
		return
	c.cit._set_owner(bid, heir)
	h._fs_want[at] = 1
	h._firm_sync()
	var got: Array = []
	for a in c.agents:
		if int(a.b) == bid:
			got.append(int(a.hh))
	t.check(got == [heir], "family %d inherited it from %d: the worker is of family %s" % [heir, was, got])

# --- 5. No home grows while the town is at its most people, and the card says that first ------------------------------

## GrowTest's real town with goods and savings for a bigger home: [sim, family, home].
func _rich() -> Array:
	var g = GrowTest.new()
	var p: Array = g._real()
	var c = p[0].colony
	var step: Array = Levels.step_cost("shelter", 1)
	for r in step.size():
		if int(step[r]) > 0:
			g._give(c, r, 400)
	p[0].step()
	var e = c.econ
	for k in DE.WORK_CLS:
		e.ledger.transfer(DE.ACC_GOV, DE.ACC_HH + k, int(e.ledger.bal(DE.ACC_GOV)) / 4, DE.Tag.BENEFIT, DE.Cause.POP_GROWTH)
	return p

func test_no_growth_at_the_cap(t) -> void:
	for full: bool in [true, false]:
		var p := _rich()
		var c = p[0].colony
		var n: int = Defs.POP_MAX - int(c.population()) - (0 if full else 1)
		for k in n:                                  # babies on the way count, as the births count them
			c.families.pregnant.append([int(c.tick) + 99999999, 0, 0])
		HomeGrowth.day(c.cit, [c.agents.size(), PackedInt32Array([p[1]])])
		t.check(c.building(p[2]).has("up") != full, "%d people and %d babies on the way: the home %s" % [c.population(), n, "grows" if c.building(p[2]).has("up") else "stays"])

func test_card_says_the_cap_first(t) -> void:
	for k in ["", "hunger", "home"]:
		var p: Array = GrowTest.new()._real()
		var c = p[0].colony
		for i in Defs.POP_MAX - int(c.population()):
			c.families.pregnant.append([int(c.tick) + 99999999, 0, 0])
		c.hunger = 3 if k == "hunger" else 0
		if k == "home":
			for b in c.buildings:
				if int(b.get("own", 0)) > 0:
					b.done = false
		var got: Dictionary = c.families.couples_stopped(c)
		t.check(got.size() == 1 and int(got.get("max", 0)) > 0, "a full town (%s): %s" % [k, got])
		t.check(FamiliesPanel.stop_words(got) == "No more children: %d people is the most a town can have." % Defs.POP_MAX, "the card: %s" % FamiliesPanel.stop_words(got))

# --- 6. The open Families card is not a day behind --------------------------------------------------------------------

func test_open_card_counts_again(t) -> void:
	var s = GrowTest.new()._real()[0]
	var c = s.colony
	c.hunger = 0
	c.stock[Defs.Res.FOOD] = 6000
	c.cit.pub[Defs.Res.FOOD] = 6000
	var sv := SubViewport.new()
	t.root.add_child(sv)
	var card = FamiliesPanel.new()
	sv.add_child(card)
	card.setup(s)
	var l: Label = card.find_child("NoChild", true, false)
	var before: String = l.text
	c.hunger = 3                                     # the town goes hungry: no day turned, no bed changed
	var n0: int = card.stop_counts
	for k in 20:                                     # two seconds of the open card, in 200 frames
		for f in 10:
			card._process(0.01)
	t.check(l.text != before and l.text.ends_with("Make more food."), "two seconds later the card says '%s' (it said '%s')" % [l.text, before])
	t.check(card.stop_counts - n0 >= 1 and card.stop_counts - n0 <= 2, "counted %d times in 200 frames" % (card.stop_counts - n0))
	card.visible = false
	c.hunger = 0
	var n1: int = card.stop_counts
	for f in 1000:
		card._process(0.01)
	t.check(card.stop_counts == n1, "closed for ten seconds: counted %d times" % (card.stop_counts - n1))
	card.visible = true
	card._process(0.01)
	t.check(l.text == before, "opened again it says at once '%s' (want '%s')" % [l.text, before])
	t.root.remove_child(sv)
	sv.free()

# --- 4. A baby on the way moves with its parent -----------------------------------------------------------------------

func test_baby_moves_with_its_parent(t) -> void:
	var p: Array = GrowTest.new()._real()
	var c = p[0].colony
	var cit = c.cit
	var fam: int = p[1]
	var other := 0
	for h in cit.hh.ids():
		if h != fam and cit.hh.size_of(h) == 2 and int(c.agent(cit.hh.members[h][1]).ls) == 0:
			other = h
	var aid: int = cit.hh.members[other][1]
	var was: int = int(c.agent(aid).sh)
	c.families.pregnant.append([int(c.tick) + 99999999, was, aid])
	Weddings._wed_child(cit, fam, aid)
	t.check(int(c.agent(aid).sh) == p[2] and was != p[2], "#%d married from home %d into home %d" % [aid, was, p[2]])
	t.check(int(c.families.pregnant.back()[1]) == p[2], "the baby is expected in home %d" % int(c.families.pregnant.back()[1]))
	c.families.pregnant.append([int(c.tick) + 99999999, p[2], int(cit.hh.members[fam][0])])
	cit.leave_family(aid)
	t.check(int(c.families.pregnant[-2][1]) == 0 and int(c.families.pregnant[-1][1]) == p[2], "moved out again: %s" % [c.families.pregnant])

# --- 8. The wedding and home growth walk with half the town away ------------------------------------------------------

## A real town of 1,000 in families of two to four, one in five alone, `away` of them soldiers (out of colony.agents,
## still in their families), chartered, with 200 homes.
func _thousand(away: int):
	Sim.citizens_new_worlds = true
	var s = Sim.new()
	s.new_game(31)
	Sim.citizens_new_worlds = false
	Sandbox.setup_new(s, Sandbox.START_TOWN)
	s.step()
	var c = s.colony
	var sizes := [3, 4, 2, 4, 1]
	var n := 0
	while c.agents.size() < 1000:
		var first := 0
		for k in sizes[n % 5]:
			var a: Dictionary = c._new_agent(c.home)
			c.agents.append(a)
			if k >= 3:
				a["ls"] = 1
			c.cit_host.added(a, first, true)
			if k == 0:
				first = int(a.id)
		n += 1
	var hs: PackedInt32Array = c.cit.hh.ids()
	var made := 0
	for r in range(3, 75):
		for k in range(-r, r + 1, 3):
			for off: Vector2i in [Vector2i(k, -r), Vector2i(k, r), Vector2i(-r, k), Vector2i(r, k)]:
				var id: int = 0
				if made < 200:
					id = c.place("shelter", posmod(c.home.x + off.x, Defs.WORLD_W), c.home.y + off.y)
				if id > 0:
					c.debug_complete(id)
					while c.cit.hh.size_of(hs[made]) == 0:
						made += 1
					c.cit._set_owner(id, hs[made])
					c.cit.hh.home[hs[made]] = id
					for aid in c.cit.hh.members[hs[made]]:
						c.cit_host.cit_set_home(aid, id)
					made += 1
	Sandbox.charter(s)
	var gone := 0
	var i: int = c.agents.size() - 1
	while gone < away and i >= 0:                    # every other one, as a draft leaves gaps everywhere
		c.agents.remove_at(i)
		gone += 1
		i -= 2 if i >= 2 else 1
	return s

func test_walk_cost_with_500_away(t) -> void:
	for away in [0, 500]:
		var s = _thousand(away)
		var cit = s.colony.cit
		var us: Array = []
		for d in 15:
			var t0 := Time.get_ticks_usec()
			var fams: Array = Weddings.day(cit)
			HomeGrowth.day(cit, fams)
			us.append(Time.get_ticks_usec() - t0)
		var homes := 0
		for h in cit.hh.ids():
			homes += int(cit.hh.home[h] > 0)
		print("AWAYCOST %d here, %d away, %d families, %d with a home, us a day: %s" % [s.colony.agents.size(), away, cit.hh.ids().size(), homes, us])
		var last: Array = us.slice(10)
		last.sort()
		t.check(s.colony.agents.size() == 1000 - away and homes >= 100, "%d here, %d homes" % [s.colony.agents.size(), homes])
		t.check(away == 0 or int(last[2]) <= 300, "%d away: a day with nothing left to do costs %d us" % [away, last[2]])

func test_walk_index_answers_as_before(t) -> void:
	var s = GrowTest.new()._real()[0]
	var c = s.colony
	var h = c.cit_host
	var gone: Dictionary = c.agents[3]
	c.agents.remove_at(3)
	var want: Array = []
	for a in c.agents:
		want.append(int(a.ls))
	if not h.has_method("cit_pass"):
		t.check(false, "one lookup for the walk")
		return
	h.cit_pass(true)
	t.check(int(h.cit_ls(int(gone.id))) == -1, "somebody away has no life stage here")
	var got: Array = []
	for a in c.agents:
		got.append(int(h.cit_ls(int(a.id))))
	t.check(got == want, "everybody else as before")
	h.cit_pass(false)
	c.agents.insert(3, gone)
	t.check(int(h.cit_ls(int(gone.id))) == int(gone.ls), "back again: found")
