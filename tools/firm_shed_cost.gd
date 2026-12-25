extends SceneTree
## Lane site-order-3 (cloud, tools/qa/cloud_firm_take.sh with TOOL=firm_shed_cost): what it costs a tick when many
## companies let somebody go at once, in a small and in the largest test town. FIRMS companies of PER people each lose one
## in the same HostColony._firm_sync. "front": their people are the first in the list, the longest way from its end;
## "spread": evenly through the list. Prints "FIRMSHED side=S pop=P layout=L firms=N us=T median=M hand=H": T = the best of
## ROUNDS, H = the best time for sending the same people away by hand, without looking for them.

const DC = preload("res://sim/citizens/defs_cit.gd")
const Take = preload("res://tools/firm_take_cost.gd")
const POPS := [160, 2000]
const FIRMS := [1, 10, 50]
const PER := 2
const ROUNDS := 40

## `n` standing workshops of nobody, known to the town by id only (nothing draws or walks here). Their ids.
static func shops(c, n: int) -> Array:
	var ids := []
	for i in n:
		var b: Dictionary = c._new_building("weaver", c.home.x, c.home.y)
		b.done = true
		c._by_id[b.id] = b
		ids.append(int(b.id))
	return ids

## Person k of company i (of n) in the list of `pop` people.
static func _place(layout: String, i: int, k: int, n: int, pop: int) -> int:
	var at := k * n + i
	return at if layout == "front" else at * pop / (n * PER)

## Everybody at his company, and every company wants one fewer than it has.
static func fill(c, ids: Array, layout: String) -> void:
	var h = c.cit_host
	h._firm_sync()                     # (the cache is of this moment, as in firm_take_cost.rows)
	h._fs_bid.clear()
	h._fs_need.clear()
	h._fs_want.clear()
	h._fs_kind.clear()
	h._fs_lv.clear()
	for i in ids.size():
		for k in PER:
			h.cit_set_job(int(c.agents[_place(layout, i, k, ids.size(), c.agents.size())].id), DC.Job.BUILDING, ids[i])
		var b = c.building(ids[i])
		h._fs_bid.append(ids[i])
		h._fs_need.append(PER - 1)
		h._fs_want.append(PER - 1)
		h._fs_kind.append(b.kind)
		h._fs_lv.append(int(b.get("lv", -1)))

## [best, median, by hand, people who left in one round] in microseconds, over `rounds` rounds.
static func cost(c, ids: Array, layout: String, rounds: int) -> Array:
	var h = c.cit_host
	var all := []
	var hand := 1 << 40
	var gone := 0
	for r in rounds:
		fill(c, ids, layout)
		var t0 := Time.get_ticks_usec()
		h._firm_sync()
		all.append(Time.get_ticks_usec() - t0)
		gone = 0
		for id in ids:
			gone += PER - int(c.building(id).workers)
		fill(c, ids, layout)
		var who := []
		for i in ids.size():
			who.append(int(c.agents[_place(layout, i, PER - 1, ids.size(), c.agents.size())].id))
		t0 = Time.get_ticks_usec()
		for id in who:
			h.cit_set_job(id, DC.Job.NONE, 0)
		hand = mini(hand, Time.get_ticks_usec() - t0)
	all.sort()
	return [all[0], all[rounds / 2], hand, gone]

func _initialize() -> void:
	var side := OS.get_environment("SIDE")
	for pop in POPS:
		var c = Take.town(pop).colony
		c.cit_host._firm_sync()
		print("FIRMSHED side=%s town pop=%d companies=%d chartered=%s" % [side, c.agents.size(), c.cit_host._fs_bid.size(), str(c.cit.chartered)])
		for a in c.agents:                 # nobody else has work
			c.cit_host.cit_set_job(int(a.id), DC.Job.NONE, 0)
		for layout in ["front", "spread"]:
			for n in FIRMS:
				var r := cost(c, shops(c, n), layout, ROUNDS)
				print("FIRMSHED side=%s pop=%d layout=%s firms=%d us=%d median=%d hand=%d%s" % [side, c.agents.size(), layout, n,
					r[0], r[1], r[2], "" if r[3] == n else " BAD left=%d" % r[3]])
	quit()
