extends SceneTree
## Lane coal-way: six towns that look for coal and for rock on the same ticks. The dearest tick must stay under 3 ms with
## the kept paths ("warm"); "cold" is the first look after a load. Lines: "CB <paths> <case> ticks=n max_ms= over_3ms=";
## the last is "CB DONE". Iron ore's look and the card's question (Colony.way_card, asked four times a second while a card is open) too.
## Run: tools/qa/cloud_coal_bench.sh
const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const R := Defs.Res

func _initialize() -> void:
	var s = Sim.new()
	s.new_game(1)
	var h: Vector2i = s.colony.home
	for i in range(1, 6):
		var at: Vector2i = s.find_landing(posmod(h.x + 400 * i, Defs.WORLD_W), h.y)
		s.add_player("Town %d" % i, "", i, at)
	for i in 60:
		s.step()
	var towns: Array = []
	for p in s.players:
		var c = p.colony
		p.explore.reveal_disc(s.world, c.home.x, c.home.y, c.OUT_R + 90)
		c.tech.done["mining"] = true
		towns.append(c)
	print("CB towns=%d" % towns.size())
	_go(s, towns, "at home", false)
	_go(s, towns, "iron ore at home", false, R.IRON_ORE)
	for r in [R.COAL, R.IRON_ORE]:
		_cards(s, towns, r)
	for c in towns:                                  # nothing left at home: the look goes farther out
		for d in c.world.deposits_in_rect(c.home.x - Defs.COLONY_RADIUS - 16, c.home.y - Defs.COLONY_RADIUS - 16,
				2 * Defs.COLONY_RADIUS + 33, 2 * Defs.COLONY_RADIUS + 33):
			c.mined[int(d.id)] = int(d.amount)
	_go(s, towns, "far", false)
	_go(s, towns, "far and rock", true)
	_go(s, towns, "iron ore far", false, R.IRON_ORE)
	_go(s, towns, "coal and iron ore far", false, R.COAL, true)
	for c in towns:
		print("CB answer %s | %s" % [c.way_out(R.COAL), c.way_out(R.IRON_ORE)])
	print("CB DONE")
	quit()

## One open card's question in the town where it is dearest: right after a building went up ("cold") and then again and again.
func _cards(s, towns: Array, r: int) -> void:
	for paths in ["cold", "warm"]:
		var top := 0
		var over := 0
		var n := 0
		for c in towns:
			c.ways = {}
			for i in (1 if paths == "cold" else 50):
				if paths == "cold":
					s.world.path_cache = null
					c._reach_memo.clear()
				var t0 := Time.get_ticks_usec()
				c.way_card(r)
				var dt := Time.get_ticks_usec() - t0
				top = maxi(top, dt)
				over += int(dt > 3000)
				n += 1
		print("CB %s card %s ticks=%d max_ms=%.2f over_3ms=%d '%s'" % [paths, Defs.RES_NAMES[r], n, top / 1000.0, over, towns[0].way_card(r)])

func _go(s, towns: Array, name: String, rock: bool, r := R.COAL, both := false) -> void:
	for paths in ["cold", "warm"]:
		if paths == "cold":
			s.world.path_cache = null
		for c in towns:
			if paths == "cold":
				c._reach_memo.clear()
			c.ways = {}
			c._way_start(r, {"say": 1})
			if both:
				c._way_start(R.IRON_ORE, {"say": 1})
			c.rock = {"low": 1, "none": 1, "told": 1, "ops": 0, "look": [c.LOOK_OUT, 0, 0, 0]} if rock else {}
		var n := 0
		var top := 0
		var top_way := 0
		var over := 0
		while n < 20000 and towns.any(func(c): return c.rock.has("look") or c.ways.values().any(func(w): return w.has("look"))):
			s.look_tick = -1                         # a new tick
			var all := 0
			for c in towns:
				var t0 := Time.get_ticks_usec()
				var way: bool = not c.rock.has("look")
				if not way:                           # as Colony.step does
					c._tick_look()
				elif not c.ways.is_empty():
					c._tick_way()
				var dt := Time.get_ticks_usec() - t0
				all += dt
				if way:
					top_way = maxi(top_way, dt)
			top = maxi(top, all)
			over += int(all > 3000)
			n += 1
		print("CB %s %s ticks=%d max_ms=%.2f look_alone_ms=%.2f over_3ms=%d" % [paths, name, n, top / 1000.0, top_way / 1000.0, over])
