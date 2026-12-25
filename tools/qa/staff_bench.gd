extends SceneTree
## Lane way-words: what HostColony._staff_step costs in the big late city (sim/dev_city.gd: 420 colonists = 2,100 citizens)
## and in the same city with 2,000 colonists (tools only). Runs on the code before the lane too. Cloud:
## tools/qa/cloud_way_words.sh "" bench.
##   "STAFF town=T state=S people=P crew=C buildings=B first_us=F avg_us=A max_us=M": the first pass with nobody at any
##       public job, then 200 more; state calm = no public site, site = a public site that waits for stone and coal
const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const DevCity = preload("res://sim/dev_city.gd")
const DC = preload("res://sim/citizens/defs_cit.gd")

func _pass(h) -> int:
	h._need_tick = -1                          # each pass counts the sites' goods anew, as on a tick of its own
	var t := Time.get_ticks_usec()
	h._staff_step(h.STAFF_TICKS - 1)
	return Time.get_ticks_usec() - t

func _row(s, town: String, state: String) -> void:
	var c = s.colony
	var h = c.cit_host
	for b in c.buildings:
		if int(b.get("own", 0)) == 0 and int(b.workers) > 0:
			c.set_workers(int(b.id), 0)
	var first := _pass(h)
	var all := 0
	var most := 0
	for i in 200:
		var u := _pass(h)
		all += u
		most = maxi(most, u)
	var posts := 0
	for b in c.buildings:
		if int(b.get("own", 0)) == 0:
			posts += int(b.workers)
	print("STAFF town=%s state=%s people=%d crew=%d buildings=%d at_posts=%d first_us=%d avg_us=%d max_us=%d" % [town, state,
		c.agents.size(), c.cit.crew_ids().size(), c.buildings.size(), posts, first, all / 200, most])

func _site(s) -> void:                         # a public site near home that waits for goods, and none in the store
	var c = s.colony
	var p: Vector3i = DevCity._spot(s, "smelter", c.home, 2, false)
	if p.x < 0:
		p = DevCity._spot(s, "storage", c.home, 2, false)
	var id: int = c.place_checked("smelter", p.x, p.y)
	print("STAFF site id=%d" % id)
	for r in [Defs.Res.STONE, Defs.Res.COAL]:
		c.cit.pub[r] = 0

func _initialize() -> void:
	for town in ["city", "crowd"]:
		Sim.citizens_new_worlds = true
		var s = Sim.new()
		s.new_game(7)
		Sim.citizens_new_worlds = false
		s.enqueue({"type": "difficulty", "tick": 0, "value": Defs.Difficulty.CHILL})
		DevCity.setup_new(s, DevCity.FAMILIES, false)
		var c = s.colony
		if town == "crowd":
			DevCity._add_people(s, 2000 - c.agents.size())
		for i in 3:
			s.step()
		_row(s, town, "calm")
		_site(s)
		_row(s, town, "site")
	print("STAFF DONE")
	quit(0)
