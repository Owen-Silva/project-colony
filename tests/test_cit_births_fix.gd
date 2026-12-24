extends RefCounted
## Lane births-fix: what the second reviewer found in families, weddings and home growth, one test for each finding.
## Every test fails on the code before its repair for its own reason. Auto-discovered.

const Defs = preload("res://sim/defs.gd")
const DE = preload("res://sim/econ/defs_econ.gd")
const HostColony = preload("res://sim/citizens/host_colony.gd")
const HomeGrowth = preload("res://sim/citizens/home_growth.gd")
const Weddings = preload("res://sim/citizens/weddings.gd")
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
