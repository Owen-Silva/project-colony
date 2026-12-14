extends RefCounted
## TEMP probe (v022-int2, not committed): which fixed seeds place the crew-wage test's farm + Town Hall.
const Sim = preload("res://sim/sim.gd")
const HostColony = preload("res://sim/citizens/host_colony.gd")
const Charter = preload("res://sim/charter.gd")
const Sandbox = preload("res://sim/sandbox.gd")
const G = preload("res://tests/test_gov_screen.gd")

func scene_test_probe(t) -> void:
	var g = G.new()
	var was_j: bool = HostColony.jobs_new_worlds
	HostColony.jobs_new_worlds = true
	var m = g._new_main(t, true)
	var good: Array = []
	for sd in [77, 1, 2, 3, 5, 7, 11, 42, 101, 4242]:
		m.start_new_game(sd, m.sim.difficulty, 1, 1, 1)
		g._steps(m, 3)
		var s = m.sim
		var c = s.colony
		if not c.cit.jobs_on:
			HostColony.jobs_after_load(s, true)
		var fid: int = g._public_building(m, "farm")
		c.tech.unlock("civics")
		var p: Vector2i = Sandbox._spot(s, Charter.KIND, s.hero_tile() + Vector2i(2, -4))
		if p.x < 0:
			p = Sandbox._spot(s, Charter.KIND, c.home)
		var hid: int = c.place_checked(Charter.KIND, p.x, p.y) if p.x >= 0 else 0
		print("PROBE seed %d farm %d hall %d at %s" % [sd, fid, hid, p])
		if fid != 0 and hid != 0:
			good.append(sd)
	HostColony.jobs_new_worlds = was_j
	print("PROBE good ", good)
	t.check(true, "probe")
	m.free()
