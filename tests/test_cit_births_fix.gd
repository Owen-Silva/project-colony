extends RefCounted
## Lane births-fix: what the second reviewer found in families, weddings and home growth, one test for each finding.
## Every test fails on the code before its repair for its own reason. Auto-discovered.

const Defs = preload("res://sim/defs.gd")
const DE = preload("res://sim/econ/defs_econ.gd")
const HostColony = preload("res://sim/citizens/host_colony.gd")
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
