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
const Commands = preload("res://sim/commands.gd")
const FamiliesPanel = preload("res://ui/families_panel.gd")
const CW = preload("res://tests/test_crew_wage.gd")
const GrowTest = preload("res://tests/test_cit_home_growth.gd")
const WedTest = preload("res://tests/test_cit_weddings.gd")
const PostTest = preload("res://tests/test_crew_post.gd")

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

func scene_test_open_card_counts_again(t) -> void:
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
	var sizes := [3, 4, 2, 4, 1, 1]              # (15 people: every other one away takes half of those who live alone)
	var n := 0
	while c.agents.size() < 1000:
		var first := 0
		for k in mini(sizes[n % 6], 1000 - c.agents.size()):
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
				if made < 200 and _open_ground(c, c.home + off):   # (past the town's border too: the walk only counts homes)
					id = c.place_checked("shelter", posmod(c.home.x + off.x, Defs.WORLD_W), c.home.y + off.y)
				if id > 0:
					c.debug_complete(id)
					while c.cit.hh.size_of(hs[made]) == 0:
						made += 1
					c.cit._set_owner(id, hs[made])
					c.cit.hh.home[hs[made]] = id
					for aid in c.cit.hh.members[hs[made]]:
						c.cit_host.cit_set_home(aid, id)
					made += 1
	print("AWAYSET %d homes placed" % made)
	Sandbox.charter(s)
	var gone := 0
	var i: int = c.agents.size() - 1
	while gone < away and i >= 0:                    # every other one, as a draft leaves gaps everywhere
		c.agents.remove_at(i)
		gone += 1
		i -= 2 if i >= 2 else 1
	return s

func _open_ground(c, p: Vector2i) -> bool:
	for k in 4:
		var x: int = posmod(p.x + k % 2, Defs.WORLD_W)
		var y: int = p.y + k / 2
		if y < 0 or y >= Defs.WORLD_H or not Defs.is_passable(c.world.tile(x, y)) or c.world.blocked.has(Defs.tkey(x, y)):
			return false
	return true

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
		var lone := 0
		for h in cit.hh.ids():
			homes += int(cit.hh.home[h] > 0)
			lone += int(cit.hh.size_of(h) == 1 and s.colony.agent(int(cit.hh.members[h][0])) == null)
		print("AWAYCOST %d here, %d away, %d families, %d with a home, %d alone and away, us a day: %s" % [s.colony.agents.size(), away, cit.hh.ids().size(), homes, lone, us])
		var last: Array = us.slice(10)
		last.sort()
		t.check(s.colony.agents.size() == 1000 - away and homes >= 100, "%d here, %d homes" % [s.colony.agents.size(), homes])
		t.check(away == 0 or lone >= 20, "%d of the people away live alone" % lone)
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

# --- 2. The home a family paid for gets its builders ------------------------------------------------------------------

## _rich, and the family's home is growing; no other site or level up is open: [sim, family, home].
func _growing() -> Array:
	var p := _rich()
	var c = p[0].colony
	HomeGrowth.day(c.cit, [c.agents.size(), PackedInt32Array([p[1]])])
	for b in c.buildings.duplicate():
		if not b.done:
			c.debug_complete(int(b.id))
	for id in c._upg.duplicate():
		if int(id) != int(p[2]):
			Levels.cancel_upgrade(c, c.building(int(id)))
	return p

func _free(c) -> int:
	var n := 0
	for aid in c.cit.crew_ids():
		var a = c.agent(int(aid))
		n += int(a != null and HostColony._free_crew(a))
	return n

func test_crew_for_a_paid_home(t) -> void:
	var p := _growing()
	var s = p[0]
	var c = s.colony
	var h = c.cit_host
	var b = c.building(p[2])
	t.check(b.has("up") and int(b.get("up_by", 0)) == int(p[1]), "the family's home is growing")
	c.cit.gov.crew_set = true                    # (the size of the crew stays as the test makes it)
	c.cit.idle_mode &= ~16                       # (and a full store sends nobody home from a job)
	var mate := 0
	for k in 24:                                 # twelve more couples, enough for a crew of 20
		var a: Dictionary = c._new_agent(c.home)
		c.agents.append(a)
		c.cit_host.added(a, mate, true)
		mate = int(a.id) if mate == 0 else 0
	var w = PostTest.new()
	w._crew(s, 20)
	var jobs := 0
	for k in 12:
		jobs += int(w._build(s, "woodcutter") > 0)
	var crew: int = c.cit.crew_ids().size()
	t.check(jobs == 12 and crew >= 20, "%d public woodcutters and %d crew" % [jobs, crew])
	for r in [Defs.Res.FOOD, Defs.Res.LOGS]:
		GrowTest.new()._give(c, r, 2000)
	for x in c.buildings:                        # everybody in the crew has a job
		var was := -1
		while x.done and int(x.get("own", 0)) == 0 and _free(c) > 0 and int(x.workers) != was and int(x.workers) < Levels.crew_max(x):
			was = int(x.workers)
			c.set_workers(int(x.id), was + 1)
	t.check(_free(c) == 0, "all %d crew are at jobs (%d free)" % [crew, _free(c)])
	var hands: int = Levels.max_builders(int(b.up))
	t.check(hands < (crew + 1) / 2 and h.staff_keep() == hands, "the %d hands the home can use stay free for it, not half of %d crew: %d" % [hands, crew, h.staff_keep()])
	var site: int = w._build(s, "storage", true)
	t.check(site > 0 and h.staff_keep() == (crew + 1) / 2, "with a public site open too, half: %d" % h.staff_keep())
	c.debug_complete(site)
	for k in 8:
		h._staff_step(h.STAFF_TICKS - 1)
	var most := _free(c)
	t.check(most == hands, "free crew after eight staffing steps: %d" % most)
	for k in 3 * Defs.DAY_TICKS:
		if not b.has("up"):
			break
		s.step()
		if b.has("up") and c._upg.size() == 1 and s.tick % h.STAFF_TICKS == 0:
			most = maxi(most, _free(c))
	t.check(Levels.lv(b) == 1 and not b.has("up"), "the home is bigger within three days: level %d, goods %s, work %d" % [
		Levels.lv(b), b.get("up_dl", []), int(b.get("up_prog", 0))])
	t.check(most > 0 and most <= hands, "never more than %d of the crew were kept free for it: %d" % [hands, most])
	for id in c._upg.duplicate():
		Levels.cancel_upgrade(c, c.building(int(id)))
	t.check(h.staff_keep() == 0, "nothing under way: nobody is kept free (%d)" % h.staff_keep())

func test_public_work_before_a_paid_home(t) -> void:
	var p := _growing()
	var s = p[0]
	var c = s.colony
	c.tech.unlock_all()
	var pub := 0
	for kind: String in ["storage", "warehouse", "farm", "woodcutter"]:
		var id: int = PostTest.new()._build(s, kind)
		if id > int(p[2]) and Levels.apply_upgrade(c, {"id": id}) == "":
			pub = id
			break
	t.check(pub > 0, "a newer public building levels up too")
	if pub == 0:
		return
	var step: Array = Levels.step_cost(String(c.building(pub).kind), int(c.building(pub).up))
	for r in step.size():
		if int(step[r]) > 0:
			GrowTest.new()._give(c, r, 400)
	c.cit_host._need_tick = -1
	PostTest.new()._crew(s, 4)
	var a = null
	for aid in c.cit.crew_ids():
		var x = c.agent(int(aid))
		if x != null and int(x.hh) != int(p[1]):
			a = x
	t.check(a != null, "somebody of the crew who is not of that family")
	if a == null:
		return
	c._release(a)
	a.task = {}
	t.check(Levels.think_upgrade(c, a, true) and int(a.task.get("to", 0)) == pub, "public work first (%d, the home is %d): %s" % [pub, p[2], a.task])
	c._release(a)
	a.task = {}
	Levels.cancel_upgrade(c, c.building(pub))
	t.check(Levels.think_upgrade(c, a, true) and int(a.task.get("to", 0)) == int(p[2]), "then the family's home: %s" % [a.task])

func test_paid_home_changes_hands(t) -> void:
	var p := _growing()
	var s = p[0]
	var c = s.colony
	var b = c.building(p[2])
	var led = c.econ.ledger
	var gov: int = led.bal(DE.ACC_GOV)
	var heir := 0
	for h in c.cit.hh.ids():
		if h != int(p[1]):
			heir = h
	c.cit._set_owner(p[2], heir)
	t.check(b.has("up") and int(b.up_by) == heir, "an heir's home goes on growing for him (%d, heir %d)" % [int(b.get("up_by", -1)), heir])
	s._apply(Commands.upgrade_cancel(s.tick, p[2]))
	t.check(b.has("up"), "the player cannot stop a family's")
	c.cit._set_owner(p[2], 0)
	t.check(b.has("up") and int(b.up_by) == 0, "a public home goes on growing as public work (%d)" % int(b.get("up_by", -1)))
	s._apply(Commands.upgrade_cancel(s.tick, p[2]))
	t.check(not b.has("up"), "and can be cancelled the normal way")
	t.check(led.bal(DE.ACC_GOV) == gov, "no money moved: %d, before %d" % [led.bal(DE.ACC_GOV), gov])

# --- 3. Brothers and sisters, a parent and his child, and somebody's husband or wife never marry ----------------------

## A town with one couple and two children of theirs, grown up and each on their own. [host, cit, first, second].
func _two_of_a_family(fams: Array) -> Array:
	var p: Array = WedTest.new()._town(fams)
	var mum: int = p[1].hh.members[p[1].hh.ids()[0]][0]
	var k1: int = p[0].add_agent(0, mum)
	var k2: int = p[0].add_agent(0, mum)
	p[1].leave_family(k1)
	p[1].leave_family(k2)
	return [p[0], p[1], k1, k2]

func _weds(cit) -> int:
	return int(cit.stats().get("weddings", 0))

func test_brothers_and_sisters_never_wed(t) -> void:
	var w = WedTest.new()
	for homes in [[0, 0, 0], [1, 0, 0], [1, 1, 0], [1, 1, 1]]:       # who of the three has a home
		var p := _two_of_a_family([[2, 0, 0]])
		var host = p[0]
		var cit = p[1]
		for i in 2:
			if homes[i] == 1:
				w._home(host, cit, "shelter", cit.household_of(p[2 + i]))
		Weddings.day(cit)
		t.check(_weds(cit) == 0, "homes %s: two children of one family do not marry (%d weddings)" % [homes, _weds(cit)])
		var other: int = host.add_agent(0, 0)
		if homes[2] == 1:
			w._home(host, cit, "shelter", cit.household_of(other))
		Weddings.day(cit)
		t.check(_weds(cit) == 1 and cit.household_of(p[2]) == cit.household_of(other) and cit.household_of(p[3]) != cit.household_of(other),
			"homes %s: the first one marries the stranger" % [homes])
		t.check(w._sound(host, cit) == "", "households sound: %s" % w._sound(host, cit))

func test_no_grown_child_for_its_brother(t) -> void:
	var w = WedTest.new()
	for strangers in [false, true]:
		var p := _two_of_a_family([[2, 0, 0], [4, 0, 0]] if strangers else [[2, 0, 0]])
		var host = p[0]
		var cit = p[1]
		var ids: PackedInt32Array = cit.hh.ids().duplicate()
		var mum: int = cit.hh.members[ids[0]][0]
		var hid: int = cit.household_of(p[3])                # the second one is back home, a third one lives there too
		cit.move_member(p[3], hid, ids[0])
		cit._dissolve(hid, ids[0], true)
		host.add_agent(0, mum)
		w._home(host, cit, "shelter", ids[0])
		if strangers:
			w._home(host, cit, "shelter", ids[1])
		var h1: int = cit.household_of(p[2])
		w._home(host, cit, "house", h1)
		Weddings.day(cit)
		if strangers:
			t.check(_weds(cit) == 1 and cit.hh.size_of(ids[0]) == 4 and cit.hh.size_of(ids[1]) == 3 and cit.hh.size_of(h1) == 2,
				"the other full home's grown child marries him (%s)" % [w._sizes(cit)])
		else:
			t.check(_weds(cit) == 0 and cit.hh.size_of(ids[0]) == 4, "nobody marries a brother out of a full home (%s)" % [w._sizes(cit)])

func test_parent_and_child_never_wed(t) -> void:
	for chartered in [true, false]:
		var p: Array = WedTest.new()._town([[1, 0, 0]])
		var host = p[0]
		var cit = p[1]
		cit.chartered = chartered
		var h: int = cit.hh.ids()[0]
		var mum: int = cit.hh.members[h][0]
		var kid: int = host.add_agent(0, mum)
		cit.leave_family(kid)
		var go := func() -> void:
			if chartered:
				Weddings.day(cit)
			else:
				cit._pair(h)
		go.call()
		t.check(_weds(cit) == 0, "charter %s: a mother and her own child do not marry" % chartered)
		var other: int = host.add_agent(0, 0)
		go.call()
		t.check(_weds(cit) == 1 and cit.household_of(mum) == cit.household_of(other), "charter %s: she marries the stranger" % chartered)

func test_no_wife_leaves_her_husband(t) -> void:
	var w = WedTest.new()
	# a couple born in the town, a grown son away at war, a small child; a single with a house
	var p: Array = w._town([[2, 0, 0], [1, 0, 0]])
	var ids: PackedInt32Array = p[1].hh.ids().duplicate()
	var two: PackedInt32Array = p[1].hh.members[ids[0]].duplicate()
	p[0].cit_agent(two[0])["born"] = 50
	p[0].cit_agent(two[1])["born"] = 40
	var son: int = p[0].add_agent(0, two[0])
	p[0].add_agent(1, two[0])
	w._home(p[0], p[1], "shelter", ids[0])
	w._home(p[0], p[1], "house", ids[1])
	p[0]._aidx.erase(son)
	Weddings.day(p[1])
	t.check(_weds(p[1]) == 0 and p[1].household_of(two[0]) == ids[0] and p[1].household_of(two[1]) == ids[0],
		"their son is away: the two stay together (%s)" % [w._sizes(p[1])])
	# three grown-ups and a baby of the first two, who are the youngest: the third one leaves
	var q: Array = w._town([[3, 0, 0], [1, 0, 0]])
	ids = q[1].hh.ids().duplicate()
	var three: PackedInt32Array = q[1].hh.members[ids[0]].duplicate()
	for i in 3:
		q[0].cit_agent(three[i])["born"] = 50 - i
	q[0].add_agent(1, three[0])
	w._home(q[0], q[1], "shelter", ids[0])
	w._home(q[0], q[1], "house", ids[1])
	Weddings.day(q[1])
	t.check(_weds(q[1]) == 1 and q[1].household_of(three[0]) == ids[0] and q[1].household_of(three[1]) == ids[0] and q[1].household_of(three[2]) == ids[1],
		"the parents of the baby stay, the third one marries (%s)" % [w._sizes(q[1])])

func test_parents_are_saved_once(t) -> void:
	var p: Array = GrowTest.new()._real()
	var s = p[0]
	var c = s.colony
	var m: PackedInt32Array = c.cit.hh.members[p[1]].duplicate()
	var kids: Array = []
	for i in 2:
		var a: Dictionary = c._new_agent(c.home)
		a["ls"] = 1
		c.agents.append(a)
		c.cit_host.added(a, m[i])                    # one born to each of the two: the same parents all the same
		kids.append(a)
	var n: int = int(kids[0].get("par", 0))
	t.check(n > 0 and int(kids[1].get("par", 0)) == n, "both have the same number: %d, %d" % [n, int(kids[1].get("par", 0))])
	var known := 0
	for a in c.agents:
		known += int(a.has("par"))
	t.check(known == 2, "nobody else has one (%d)" % known)
	var text := JSON.stringify(s.to_dict())
	t.check(text.count("\"par\":") == 2, "in the save once for each: %d" % text.count("\"par\":"))
	var again = Sim.new()
	again.from_dict(JSON.parse_string(text))
	t.check(again.state_hash() == s.state_hash(), "a loaded town has the same hash")
	t.check(int(again.colony.agent(int(kids[0].id)).get("par", 0)) == n, "and the same number")
	var before: int = s.state_hash()
	kids[1]["par"] = n + 1
	t.check(s.state_hash() != before, "the number is part of the hash")
