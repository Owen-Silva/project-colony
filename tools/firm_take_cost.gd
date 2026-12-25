extends SceneTree
## Lane small-7 point 6 (cloud, tools/qa/cloud_firm_take.sh): what the firms' search for workers costs a tick, in a signed
## town of 2,000 people where nobody is idle and SHORT companies are under their count: the worst standing case, every
## one of them looks and finds nobody. Prints "FIRMTAKE side=S short=N pop=P us=T" (T = the best of ROUNDS, one
## HostColony._firm_sync). tests/test_small7_firms.gd builds its towns with the same helpers.

const Defs = preload("res://sim/defs.gd")
const DC = preload("res://sim/citizens/defs_cit.gd")
const HostColony = preload("res://sim/citizens/host_colony.gd")
const CW = preload("res://tests/test_crew_wage.gd")
const ROUNDS := 60

## A signed citizens town grown to `pop` people (couples off one boat, as test_crew_wage._town adds them).
static func town(pop: int, seed: int = 43):
	var s = CW._town(seed, true)
	var c = s.colony
	var founder := 0
	var second := false
	while c.agents.size() < pop:
		var a: Dictionary = c._new_agent(c.home)
		c.agents.append(a)
		c.cit_host.added(a, founder if second else 0, true)
		founder = int(a.id)
		second = not second
	s.step()
	return s

## The first standing building.
static func _some_building(c) -> int:
	for b in c.buildings:
		if b.done:
			return int(b.id)
	return 0

## Everybody free goes to work, so that a search finds nobody.
static func nobody_idle(c, bid: int) -> int:
	for a in c.agents:
		if HostColony._firm_idle(a):
			c.cit_host.cit_set_job(int(a.id), DC.Job.BUILDING, bid)
	var left := 0
	for a in c.agents:
		if HostColony._firm_idle(a):
			left += 1
	return left

## `n` companies under their count: the rows _firm_rows would keep, all at building `bid`, each wanting 5 more.
static func rows(c, n: int, bid: int) -> void:
	var h = c.cit_host
	h._firm_sync()                     # (the cache is of this moment: handover_same holds until the economy moves)
	h._fs_bid.clear()
	h._fs_need.clear()
	h._fs_want.clear()
	h._fs_kind.clear()
	h._fs_lv.clear()
	var b = c.building(bid)
	for i in n:
		h._fs_bid.append(bid)
		h._fs_need.append(int(b.workers) + 5)
		h._fs_want.append(int(b.workers) + 5)
		h._fs_kind.append(b.kind)
		h._fs_lv.append(int(b.get("lv", -1)))

static func best_us(c, rounds: int) -> int:
	var best := 1 << 40
	for r in rounds:
		var t0 := Time.get_ticks_usec()
		c.cit_host._firm_sync()
		best = mini(best, Time.get_ticks_usec() - t0)
	return best

func _initialize() -> void:
	var side := OS.get_environment("SIDE")
	var s = town(2000)
	var c = s.colony
	var bid := _some_building(c)
	rows(c, 0, bid)
	var left := nobody_idle(c, bid)
	print("FIRMTAKE side=%s town pop=%d idle=%d chartered=%s building=%d" % [side, c.agents.size(), left,
		str(c.cit.chartered), bid])
	for n in [0, 1, 30]:
		rows(c, n, bid)
		print("FIRMTAKE side=%s short=%d pop=%d us=%d rows=%d" % [side, n, c.agents.size(), best_us(c, ROUNDS),
			c.cit_host._fs_bid.size()])
	quit()
