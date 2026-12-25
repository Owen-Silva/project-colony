extends RefCounted
## Probe for part 1 (goes again before the lane is done): who takes the charter town's last jobs, and when.
const Skies = preload("res://tests/sky.gd")
const CH = preload("res://tests/test_citizens_charter.gd")

func test_probe_jobs(_t) -> void:
	for live in [false, true]:
		for sd in [31, 32, 7]:
			Skies.under(live, func(_l): _jobs(live, sd))

func _jobs(live: bool, sd: int) -> void:
	var s = CH._town(sd)
	var c = s.colony
	var was := {}
	for i in 12600:
		var now := {}
		for a in c.agents:
			if int(a.b) != 0:
				now[int(a.id)] = [int(a.b), int(a.get("job", 0)), int(a.get("cj", 0))]
		var gone := []
		for id in was:
			if not now.has(id):
				var b = c.building(was[id][0])
				gone.append([id, was[id], "gone" if b == null else [b.kind, b.get("own", 0), b.get("workers", -1), b.get("want", -1)]])
		var came := []
		for id in now:
			if not was.has(id):
				came.append([id, now[id]])
		if not gone.is_empty() or (not came.is_empty() and i > 0):
			print("PROBE2 live=%s seed %d t%d day %d planet %d hour %d: %d in work, left %s, came %s" % [live, sd, i, s.day, s.day_time, Skies.hour(s), now.size(), str(gone.slice(0, 3)), str(came.slice(0, 3))])
		if i % 3000 == 0:
			var kinds := {}
			for b in c.buildings:
				var k := "%s own %d want %s has %d" % [b.kind, int(b.get("own", 0)) , b.get("want", "-"), int(b.get("workers", 0))]
				if int(b.get("workers", 0)) > 0 or int(b.get("own", 0)) == 0:
					kinds[k] = int(kinds.get(k, 0)) + 1
			print("PROBE2 live=%s seed %d t%d in work %d: %s" % [live, sd, i, now.size(), str(kinds).left(420)])
		was = now
		s.step()
