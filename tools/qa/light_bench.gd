extends SceneTree
## Lane power-coal: what the crew's step (CitHost._staff_step) and the question "how much may this workshop draw"
## (avail_for) cost in a town with 12 coal stations on one grid of about 100 buildings. Lines: "LB <case> n= avg_us= max_us=".
## The last is "LB DONE". Run old and new on one runner: tools/qa/cloud_light_bench.sh
const Defs = preload("res://sim/defs.gd")
const BrickT = preload("res://tests/test_bricks.gd")
const FirstT = preload("res://tests/test_brick_first.gd")
const CrewT = preload("res://tests/test_crew_post.gd")
const R = Defs.Res

func _initialize() -> void:
	var s = BrickT._asking()
	var c = s.colony
	var h = c.cit_host
	CrewT.new()._crew(s, 30)
	var gens: Array = []
	var at: Vector2i = BrickT._spot(s, 14, 8)
	for i in 12:
		var g := BrickT._add(s, "coal_generator", at + Vector2i((i % 4) * 4, (i / 4) * 3))
		gens.append(g)
	for i in 30:
		BrickT._add(s, "power_pole", at + Vector2i((i % 10) * 2 - 1, (i / 10) * 3 - 1))
	for i in 50:
		BrickT._add(s, "machine_shop" if i % 5 == 0 else "house", at + Vector2i((i % 10) * 4 - 12, 12 + (i / 10) * 4))
	var kiln := FirstT._shop(s, "kiln")
	c.econ.gov.set_reserve(R.COAL, 100)
	FirstT._hold(c, R.COAL, 900)
	print("LB buildings=%d networks=%d net0=%d" % [c.buildings.size(), c.power.networks.size(), int(c.power.net_of(int(gens[0].id)))])
	for burning in [0, 1]:
		for crew in [0, 1]:
			var n := 0
			var sum := 0
			var top := 0
			for k in 300:
				for g in gens:
					g["fuel"] = 1000 * burning
					g.inp[R.COAL] = 4
					if int(g.workers) != crew:
						c.set_workers(int(g.id), crew)
				var t0 := Time.get_ticks_usec()
				h._staff_step(h.STAFF_TICKS * (k + 1) - 1)
				var us := Time.get_ticks_usec() - t0
				n += 1
				sum += us
				top = maxi(top, us)
			print("LB staff_step burning=%d crew=%d n=%d avg_us=%d max_us=%d" % [burning, crew, n, sum / n, top])
	for g in gens:
		for crew in [1]:
			c.set_workers(int(g.id), crew)
	for b in [gens[0], kiln]:
		var t0 := Time.get_ticks_usec()
		for k in 20000:
			h.avail_for(b, R.COAL)
		print("LB avail_for %s n=20000 avg_ns=%d" % [b.kind, (Time.get_ticks_usec() - t0) / 20])
	print("LB DONE")
	quit()
