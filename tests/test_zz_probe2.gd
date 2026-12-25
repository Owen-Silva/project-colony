extends RefCounted
## Probe (goes again before the lane is done): what the charter town's families do instead of their workplaces, and
## when the town works again.
const Skies = preload("res://tests/sky.gd")
const CH = preload("res://tests/test_citizens_charter.gd")
const DC = preload("res://sim/citizens/defs_cit.gd")
const Defs = preload("res://sim/defs.gd")

func test_probe_jobs(_t) -> void:
	print("PROBE4 jobs by number: %s" % [DC.Job])
	for live in [false, true]:
		for sd in [31, 32]:
			Skies.under(live, func(_l): _jobs(live, sd))

func _jobs(live: bool, sd: int) -> void:
	var s = CH._town(sd)
	var c = s.colony
	for i in 3 * Defs.DAY_TICKS + 1:
		if i in [0, 10, 1000] or i % 3000 == 0:
			var by := {}
			var work := 0
			for a in c.agents:
				by[int(a.get("job", 0))] = int(by.get(int(a.get("job", 0)), 0)) + 1
				work += int(int(a.b) != 0)
			var goods := 0
			for r in Defs.FOOD_EAT_ORDER:
				goods += int(c.stock[r])
			print("PROBE4 live=%s seed %d t%d day %d hour %d storm %s: in work %d, jobs %s, food %d, people %d, hungry %d" % [live, sd, i, s.day, Skies.hour(s), Skies.stormy(s), work, by, goods, c.agents.size(), CH._hungry(c)])
		s.step()
