extends SceneTree
## Lane way-words: what HostColony._staff_step costs in the big late city (sim/dev_city.gd: 420 colonists = 2,100 citizens)
## and in the same city with 2,000 colonists (tools only). Runs on the code before the lane too. Cloud:
## tools/qa/cloud_way_words.sh "" bench.
##   "STAFF town=T state=S people=P crew=C buildings=B first_us=F avg_us=A max_us=M": the first pass with nobody at any
##       public job, then 200 more; state calm = no public site, site = a public site that waits for stone and coal,
##       posts = that site and six outposts with a quarry each, stone lying at three, one quarry cut off by water;
##       cold_us = 40 passes with the ways to the buildings asked anew each time, turns_us = the taking of turns alone
const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const DevCity = preload("res://sim/dev_city.gd")
const DC = preload("res://sim/citizens/defs_cit.gd")
const SD = preload("res://tests/test_stone_dry.gd")

class Quiet:                                   # the tests' helpers want somebody to tell
	func check(ok: bool, what := "") -> void:
		if not ok:
			print("STAFF NOT SO: %s" % what)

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
	var cold := 0
	for i in 40:
		c._reach_memo.clear()
		cold += _pass(h)
	var look := 0                              # the dearest look for a way of a round, nothing known (this commit only)
	var known := 0                             # and one look on average when the ways are known
	if h.has_method("_look_way"):
		for i in c.buildings.size():
			c._reach_memo.clear()
			var t := Time.get_ticks_usec()
			h._look_way(i)
			look = maxi(look, Time.get_ticks_usec() - t)
		for i in c.buildings.size():
			h._look_way(i)
		var t0 := Time.get_ticks_usec()
		for i in c.buildings.size():
			h._look_way(i)
		known = (Time.get_ticks_usec() - t0) * 10 / c.buildings.size()
	print("STAFFLOOK town=%s state=%s dearest_us=%d known_us10=%d" % [town, state, look, known])
	var turns := 0
	if h.has_method("_take_turns"):
		var few := []
		var bits: int = h._goods_missing(few)
		for i in 40:
			var t := Time.get_ticks_usec()
			h._take_turns(bits, few)
			turns += Time.get_ticks_usec() - t
	print("STAFF town=%s state=%s people=%d crew=%d buildings=%d at_posts=%d first_us=%d avg_us=%d max_us=%d cold_us=%d turns_us=%d" % [town, state,
		c.agents.size(), c.cit.crew_ids().size(), c.buildings.size(), posts, first, all / 200, most, cold / 40, turns / 40])

## Six outposts beyond home, each with a quarry on rock; stone lies at every second one; the last quarry gets water all round.
func _posts(s) -> void:
	var c = s.colony
	var t := Quiet.new()
	var last: Dictionary = {}
	var n := 0
	for off: Vector2i in [Vector2i(70, 0), Vector2i(-70, 0), Vector2i(70, 45), Vector2i(-70, 45), Vector2i(70, -45), Vector2i(-70, -45),
			Vector2i(110, 0), Vector2i(-110, 0), Vector2i(110, 45), Vector2i(-110, 45), Vector2i(110, -45), Vector2i(-110, -45)]:
		if n == 6:
			break
		var p := Vector2i(-1, -1)
		for o: Vector2i in c._rings(20):
			var q := Vector2i(posmod(c.home.x + off.x + o.x, Defs.WORLD_W), c.home.y + off.y + o.y)
			var ok: bool = Defs.tile_dist(q, c.home) > Defs.COLONY_RADIUS + 4
			for oy in range(-1, 3):
				for ox in range(-1, 3):
					ok = ok and s.world.passable(q.x + ox, q.y + oy)
			if ok and not c._cut_off(q.x, q.y, Vector2i(2, 2)):
				p = q
				break
		if p.x == -1:
			continue
		SD._paint(s, p, 60)
		s.player(0).explore.reveal_disc(s.world, p.x, p.y, 30)
		var pair: Array = SD._op_town(t, s, p)
		if pair.size() < 2:
			continue
		if n % 2 == 0:
			pair[0]["ostore"] = {Defs.Res.STONE: 40}
		last = pair[1]
		n += 1
	if last.is_empty():
		return
	var size := Vector2i(int(last.w), int(last.h))
	for y in range(-3, size.y + 3):
		for x in range(-3, size.x + 3):
			if x == -3 or y == -3 or x == size.x + 2 or y == size.y + 2:
				s.world.set_tile(posmod(int(last.x) + x, Defs.WORLD_W), int(last.y) + y, Defs.Terrain.WATER)
	c._reach_memo.clear()                      # painted water is no building change: the kept ways go by hand
	if c.cit_host.has_method("_look_way"):
		for i in c.buildings.size():
			c.cit_host._look_way(i)
	print("STAFF outposts=%d cut_off=%s" % [n, c._cut_off(int(last.x), int(last.y), size)])
	c.cit.pub[Defs.Res.STONE] = 0
	c.cit.pub[Defs.Res.COAL] = 0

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
		_posts(s)
		_row(s, town, "posts")
	print("STAFF DONE")
	quit(0)
