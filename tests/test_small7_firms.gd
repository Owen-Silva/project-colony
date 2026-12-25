extends RefCounted
## Lane small-7 point 6: companies short of workers search the town once a tick between them, not once each, and hire
## exactly the people they hired before, in the same order. Auto-discovered.

const DC = preload("res://sim/citizens/defs_cit.gd")
const HostColony = preload("res://sim/citizens/host_colony.gd")
const Cost = preload("res://tools/firm_take_cost.gd")

## What a tick did before the repair: every company under its count looks through everybody from the first one on.
func _old_sync(h) -> void:
	var c = h.c
	for i in h._fs_bid.size():
		var b = c.building(int(h._fs_bid[i]))
		if b == null or not b.done:
			continue
		var want: int = h._fs_want[i]
		var have := int(b.workers)
		if have > want:
			h._firm_shed(int(b.id), have - want)
		elif have < want:
			var n := want - have
			var owner := int(b.get("own", 0))
			if owner > 0 and h.cit.hh.is_alive(owner):
				for aid in h.cit.hh.members[owner]:
					var m = h._agent(int(aid))
					if n > 0 and m != null and HostColony._firm_idle(m):
						h.cit_set_job(int(aid), DC.Job.BUILDING, int(b.id))
						n -= 1
			for a in c.agents:
				if n <= 0:
					break
				if HostColony._firm_idle(a):
					h.cit_set_job(int(a.id), DC.Job.BUILDING, int(b.id))
					n -= 1

func _who(c) -> Array:
	var out := []
	for a in c.agents:
		out.append([int(a.id), int(a.b), int(a.get("job", 0)), int(a.get("jt", 0))])
	return out

func test_small7_same_people_hired(t) -> void:
	var a = Cost.town(160)
	var b = Cost.town(160)
	t.check(a.state_hash() == b.state_hash(), "two towns alike to begin with")
	var ha = a.colony.cit_host
	var hb = b.colony.cit_host
	ha._firm_sync()
	hb._firm_sync()
	var firms: int = ha._fs_bid.size()
	t.check(firms >= 3, "three companies or more (%d)" % firms)
	var moved := 0
	var filled := 0
	for turn in 8:
		for i in firms:
			var w: int = (i * 5 + turn * 3) % 7        # some let people go in the middle of others looking for them
			if turn == 5:
				w = 60                                   # more than there are people
			ha._fs_want[i] = w
			hb._fs_want[i] = w
		var before := _who(a.colony)
		ha._firm_sync()
		_old_sync(hb)
		var now := _who(a.colony)
		moved += 0 if now == before else 1
		t.check(now == _who(b.colony), "turn %d: the same people at the same companies" % turn)
		t.check(a.state_hash() == b.state_hash(), "turn %d: the same town" % turn)
		if turn == 5:
			for x in a.colony.agents:
				filled += 1 if HostColony._firm_idle(x) else 0
	t.check(moved >= 6, "people did change places (%d of 8 turns)" % moved)
	t.check(filled == 0, "with too few people nobody is left over (%d)" % filled)

func test_small7_one_search_for_all(t) -> void:
	var s = Cost.town(700)
	var c = s.colony
	var bid: int = Cost._some_building(c)
	Cost.rows(c, 0, bid)
	t.check(Cost.nobody_idle(c, bid) == 0, "nobody idle")
	Cost.rows(c, 1, bid)
	var one: int = maxi(1, Cost.best_us(c, 25))
	Cost.rows(c, 30, bid)
	t.check(c.cit_host._fs_bid.size() == 30, "thirty companies short of people")
	var many: int = Cost.best_us(c, 25)
	t.check(many < one * 6, "thirty companies look about as long as one (%d us against %d us)" % [many, one])
