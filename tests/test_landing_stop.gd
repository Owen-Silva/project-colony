extends RefCounted
## The stop flag of a landing search (sim/space/books.gd Stop), without a clock: how often the search looks at it, that it
## ends at once when the flag is on, and that a flag nobody sets changes nothing.

const Sim = preload("res://sim/sim.gd")
const Landing = preload("res://sim/space/landing.gd")
const Books = preload("res://sim/space/books.gd")
const LandingSearch = preload("res://game/landing_search.gd")
const F = preload("res://tests/test_space_flights.gd")

## A flag that counts how often it is looked at and is on after `most` looks.
class Counted extends RefCounted:
	var n := 0
	var most := 1 << 40
	var on: bool:
		get:
			n += 1
			return n > most

func _made(t) -> Dictionary:
	var u = F._game()[0]
	for id in range(1, 400):
		if u.gal().has_body(id) and u.can_make(id):
			var b: Dictionary = u.gal().body(id)
			return {"seed": int(b.seed), "params": (b.params as Dictionary).duplicate(true)}
	t.check(false, "setup: a planet")
	return {}

func test_the_flag_is_looked_at_by_the_row(t) -> void:
	var b := _made(t)
	Sim.warm_ground()
	var world = Sim.planet_ground(b.seed, b.params).world
	for i in 5:
		var x: int = Sim.Defs.WORLD_W * i / 5
		var y: int = Sim.Defs.WORLD_H / 2
		var plain: Dictionary = Landing.find(world, x, y)
		var c := Counted.new()
		t.check(Landing.find(world, x, y, c) == plain, "start %d: a flag nobody sets changes nothing" % i)
		t.check(c.n > 0 and c.n * 8 < int(plain.looked), "start %d: looked at %d times for %d tiles" % [i, c.n, plain.looked])
		for most: int in [0, 1, c.n / 2, c.n - 1]:
			var s := Counted.new()
			s.most = most
			Landing.find(world, x, y, s)
			t.check(s.n <= most + 3, "start %d: on after %d looks, it ends there (%d looks)" % [i, most, s.n])

## The first look for a landing point takes up to 64 draws, more than a second on some planets: one look per draw.
func test_the_flag_ends_the_draws(t) -> void:
	var b := _made(t)
	var most_looks := 0
	for land_seed: int in range(b.seed, b.seed + 12):
		var plain: Vector2i = Sim.Player.land_point(land_seed, 0, null)
		var c := Counted.new()
		t.check(Sim.Player.land_point(land_seed, 0, null, c) == plain, "seed %d: a flag nobody sets changes nothing" % land_seed)
		t.check(c.n > 0, "seed %d: the flag is looked at" % land_seed)
		most_looks = maxi(most_looks, c.n)
		var s := Counted.new()
		s.most = 0
		Sim.Player.land_point(land_seed, 0, null, s)
		t.check(s.n == 1, "seed %d: on: it ends before the first draw (%d looks)" % [land_seed, s.n])
	print("  most draws %d" % most_looks)

func test_a_stopped_planet_hands_back_nothing(t) -> void:
	var b := _made(t)
	Sim.warm_ground()
	var stop := Books.Stop.new()
	stop.on = true
	t.check(Sim.planet_ground(b.seed, b.params, stop).is_empty(), "nothing to read by mistake")

## A planet like home ends right after the draws, with no search behind them that would look at the flag.
func test_stopped_in_the_draws_hands_back_nothing(t) -> void:
	Sim.warm_ground()
	var c := Counted.new()
	var whole: Dictionary = Sim.planet_ground(424242, {}, c)
	t.check(not Landing.is_away(whole.world.gen) and c.n >= 3, "setup: a planet like home, looked at %d times" % c.n)
	for most: int in [1, c.n - 2]:                 # on at the first draw, and at the last
		var s := Counted.new()
		s.most = most
		t.check(Sim.planet_ground(424242, {}, s).is_empty(), "on after %d looks: nothing to read by mistake" % most)

func test_the_flag_is_never_set_while_somebody_can_take_the_answer(t) -> void:
	var rd = Books.Reader.new()
	var stop = rd.stop
	rd.make(func(): return {"on": stop.on})
	t.check(not rd.take().on and not stop.on, "taken: never on")
	rd = null
	t.check(not stop.on, "let go after it was taken: nothing to stop")

## The search of a window (game/landing_search.gd): the flag stays off as long as the search is kept, also when nobody looks
## at it for a while (the window is shut), and when it is let go after its answer has come in.
func test_a_kept_search_is_never_stopped(t) -> void:
	var u = F._game()[0]
	for id in range(1, 400):
		if u.gal().has_body(id) and u.can_make(id):
			var held: Array = [LandingSearch.new(u, id, 0)]
			var stop = held[0]._reader.stop
			while held[0].waits():
				t.check(not stop.on, "the worker is busy: off")
				OS.delay_msec(50)
				held[0].step()
			t.check(not stop.on and u._looks.has(id) and u._far[id].size() == u.STARTS, "it came in whole")
			held.clear()
			t.check(not stop.on, "let go after that: nothing to stop")
			return
	t.check(false, "setup: a planet")
