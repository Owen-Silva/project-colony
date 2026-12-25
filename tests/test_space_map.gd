extends RefCounted
## The space map's rules (ui/space_map.gd): what it shows is only what `known` holds, and an unscanned star or world
## gives away nothing (words, disc size, picture, counts). The real clicks, wheel and keys: tools/qa/space_map_qa.gd.

const SpaceMap = preload("res://ui/space_map.gd")
const Art = preload("res://ui/space_map_art.gd")
const FlightScreen = preload("res://ui/flight_screen.gd")
const Galaxy = preload("res://sim/space/galaxy.gd")
const OrbitView = preload("res://ui/orbit_view.gd")
const LandingPicker = preload("res://ui/landing_picker.gd")
const LandingSearch = preload("res://game/landing_search.gd")
const SpaceUi = preload("res://game/space_ui.gd")
const F = preload("res://tests/test_space_flights.gd")
const RestTest = preload("res://tests/test_space_rest.gd")

const NOTHING := {"systems": {}, "bodies": {}}
const AREA := Vector2(420, 240)

func _charted(sys: int) -> Dictionary:
	return {"systems": {sys: true}, "bodies": {}}

func _all(g: Galaxy) -> Dictionary:
	var k := {"systems": {}, "bodies": {}}
	for sys in g.size:
		k.systems[sys] = true
		for id in g.body_ids(sys):
			k.bodies[id] = true
	return k

func test_space_map_unscanned_leaks_nothing(t) -> void:
	var g := Galaxy.new(777, 100)
	var star := {}
	var looks := {}
	for sys in range(1, g.size):
		star[str(SpaceMap.system_card(g, NOTHING, sys))] = true
		t.check(SpaceMap.shown_bodies(g, NOTHING, sys).is_empty(), "system %d shows worlds before anything is known" % sys)
		var k := _charted(sys)
		var s := g.system(sys)
		t.check(SpaceMap.shown_bodies(g, k, sys).size() == s.planets, "system %d: a charted star shows its planets, no moons" % sys)
		var c := str(SpaceMap.system_card(g, k, sys))
		if s.bodies != s.planets and s.bodies > 12:
			t.check(not c.contains(str(s.bodies)), "system %d: the card gives the number of worlds away: %s" % [sys, c])
		for id in SpaceMap.shown_bodies(g, k, sys):
			looks[str(SpaceMap.body_card(g, k, id, "Home"))] = true
		for it in SpaceMap.system_layout(g, k, sys, AREA):
			looks["r%d" % it.r] = true
	t.check(star.size() == 1, "every unknown star has the same card (got %d)" % star.size())
	t.check(looks.size() == 2, "every unscanned planet has the same card and the same disc size: %s" % [looks.keys()])
	t.check(Art.unknown(6) == Art.unknown(6), "one picture for all of them")

func test_space_map_known_worlds_only(t) -> void:
	var g := Galaxy.new(1, 100)
	var id := -1                       # a planet with moons, outside home
	for sys in range(1, g.size):
		for b in g.body_ids(sys):
			if id < 0 and g.body(b).moons >= 2:
				id = b
	var sys := Galaxy.system_of(id)
	var k := {"systems": {}, "bodies": {id: true}}
	t.check(SpaceMap.shown_bodies(g, k, sys) == PackedInt32Array([id]), "an uncharted star shows just the scanned world")
	var c := SpaceMap.system_card(g, k, sys)
	t.check(c.title == g.system_name(sys) and c.sub == SpaceMap.NOT_SCANNED, "its name is earned with the world, its class is not: %s" % [c])
	k.systems[sys] = true
	var shown := SpaceMap.shown_bodies(g, k, sys)
	t.check(shown.size() == int(g.system(sys).planets) + int(g.body(id).moons), "charted: all planets and the scanned one's moons")
	for m in g.moon_ids(id):
		t.check(SpaceMap.body_card(g, k, m).title == SpaceMap.UNKNOWN_MOON, "its moons still wait for a scan")
	var moon: int = g.moon_ids(id)[1]
	var mk := {"systems": {sys: true}, "bodies": {moon: true}}
	t.check(SpaceMap.shown_bodies(g, mk, sys).size() == int(g.system(sys).planets) + 1, "a scanned moon shows, its sisters do not")
	t.check(str(SpaceMap.body_card(g, mk, moon).lines).contains(SpaceMap.UNKNOWN_PLANET), "the moon's planet stays unnamed")
	var full := SpaceMap.body_card(g, k, id)
	t.check(full.title == g.body_name(id) and full.sub == Galaxy.KIND_TEXT[g.body(id).kind], "a scanned world has its name and kind")
	t.check(SpaceMap.body_card(g, NOTHING, 0, "Tessa").title == "Tessa", "home is always known, under the player's own name")

func test_space_map_layout_fits(t) -> void:
	for seed_n in [1, 777]:
		var g := Galaxy.new(seed_n, 100)
		var k := _all(g)
		var half := AREA * 0.5
		var out := 0
		var touch := 0
		var cut := 0
		for sys in g.size:
			var items := SpaceMap.system_layout(g, k, sys, AREA)
			t.check(items.size() == g.system(sys).bodies, "system %d: all worlds are placed" % sys)
			for i in items.size():
				var p: Vector2 = items[i].pos
				var r: float = items[i].r
				if absf(p.x) + r + 1 > half.x or absf(p.y) + r + 1 > half.y:
					out += 1
				if int(g.body(items[i].id).rings) == 1 and p.x + r * Art.RING_OUT + 1 > half.x:
					cut += 1
				for j in i:
					if p.distance_to(items[j].pos) < r + float(items[j].r) + 1.0:
						touch += 1
		t.check(out == 0, "seed %d: %d worlds stick out of the map" % [seed_n, out])
		t.check(cut == 0, "seed %d: %d rings are cut off at the edge" % [seed_n, cut])
		t.check(touch == 0, "seed %d: %d pairs of worlds touch" % [seed_n, touch])
	for size in Galaxy.SIZES:
		for it in SpaceMap.galaxy_layout(Galaxy.new(5, size), AREA):
			t.check(absf(it.pos.x) < AREA.x * 0.5 - 6 and absf(it.pos.y) < AREA.y * 0.5 - 6, "size %d: star %d is on the map" % [size, it.id])

func scene_test_space_map_levels(t) -> void:
	var m := SpaceMap.new()
	t.root.add_child(m)
	var shut := [0]
	m.closed.connect(func(): shut[0] += 1)
	var g := Galaxy.new(777, 100)
	m.open(g, _all(g), "Tessa")
	t.check(m.is_open() and m.level_system == -1, "opens on the galaxy")
	m.open_system(0)
	t.check(m.level_system == 0 and m.selected == 0, "the home system opens with the home planet picked")
	t.check(m.card_title.text == "Tessa", "card title: %s" % m.card_title.text)
	m.set_known(NOTHING)
	t.check(m.level_system == 0 and m.is_open(), "new knowledge keeps the level")
	m.back()
	t.check(m.level_system == -1 and m.selected == 0 and shut[0] == 0, "back: the galaxy, home star still picked")
	m.back()
	t.check(not m.is_open() and shut[0] == 1, "back again closes it, once")
	m.free()

## On a phone the planets of my sun stand close together: the name of one, or the time left of a ship, lay on a ship over
## the next. Every name and time is there, none lies on a ship, and one that had to move lies on no world either. The time
## of a ship never does: just after the start it lay over the small moon of my own planet, on the widest map as well.
func scene_test_space_map_names_off_the_ships(t) -> void:
	var m := SpaceMap.new()
	t.root.add_child(m)
	var on_ship := []
	var on_world := []
	var lost := []
	var on_name := []
	var others := []
	var far := [0.0, ""]
	var moved := 0
	for seed_n in [777, 1, 5]:
		var g := Galaxy.new(seed_n, 100)
		m.open_travel(g, _all(g), "Zen Orsak", {"target": -1, "tick": 0})
		for area: Vector2 in [Vector2(290, 188), Vector2(363, 300), AREA]:
			m.map.size = area * SpaceMap.GameTheme.ui_scale
			t.check(m._area() == area, "the map is %s, wanted %s" % [m._area(), area])
			for it in m._items.duplicate():
				if it.parent >= 0 or it.id == Galaxy.HOME:
					continue
				for tick in [100, 900, 1500, 2300, 2900]:
					m.selected = it.id
					m.travel = {"target": it.id, "tick": tick, "ships": _crowd(it.id)}
					var what := "seed %d, %s, planet %d, tick %d" % [seed_n, area, it.id, tick]
					var names: Array = m._system_names()
					for n in names:
						for o in names:
							if int(o[0][1]) < int(n[0][1]) and n[1].intersects(o[1]):
								on_name.append("%s: '%s' on '%s'" % [what, n[0][3], o[0][3]])
						var gap: float = (n[1].get_center() - n[0][4].get_center()).abs().max((n[1].size + n[0][4].size) * 0.5) \
							.distance_to((n[1].size + n[0][4].size) * 0.5)
						if gap > far[0]:
							far = [gap, "%s: '%s' (%d)" % [what, n[0][3], n[0][1]]]
						for s in m._ships():
							if n[1].intersects(m._ship_box(s, m._ship_at(s, m._way(s)))):
								on_ship.append("%s: '%s' on ship %d" % [what, n[0][3], s.id])
						var first: bool = n[1].position.distance_to(n[0][2] - Vector2(n[1].size.x * 0.5, 1)) < 3.0
						if first and int(n[0][1]) >= 0:
							continue
						moved += int(not first)
						for o in m._items:
							if n[1].intersects(Rect2(m._at(o.pos), Vector2.ZERO).grow(m._radius(o))):
								on_world.append("%s: '%s' on world %d" % [what, n[0][3], o.id])
					var there := names.map(func(n): return int(n[0][1]))
					for id in [-1001, -1002, it.id, Galaxy.HOME]:
						if id not in there:
							lost.append("%s: %d" % [what, id])
					for o in m._items:
						if o.parent < 0 and o.id not in there:
							others.append("%s: %d" % [what, o.id])
	t.check(on_ship.is_empty(), "%d names lie on a ship: %s" % [on_ship.size(), on_ship.slice(0, 4)])
	t.check(moved > 0 and on_world.is_empty(), "%d names lie on a world (%d moved): %s" % [on_world.size(), moved, on_world.slice(0, 4)])
	t.check(lost.is_empty(), "%d names have no place: %s" % [lost.size(), lost.slice(0, 6)])
	t.check(on_name.is_empty(), "%d names lie on a name: %s" % [on_name.size(), on_name.slice(0, 4)])
	t.check(others.is_empty(), "%d names of other planets have no place: %s" % [others.size(), others.slice(0, 6)])
	t.check(far[0] <= 32.0, "a name %.1f art px from its world or ship: %s" % far)
	m.free()

## Five ships at one planet: one on a route there, one on its way home, two in orbit, one that comes down.
func _crowd(id: int) -> Array:
	return [_row(1, 1, 0, id).merged({"route_to": id, "route": {"on": 1}}), _row(2, 1, id, 0),
		_row(3, 5, 0, id), _row(4, 5, 0, id), _row(5, 2, 0, id)]

func _row(id: int, phase: int, from: int, to: int) -> Dictionary:
	return {"id": id, "name": "Ship %d" % id, "kind": id % 3, "phase": phase, "from": from, "to": to, "start": 0, "end": 3000}

class Hud extends RefCounted:
	var root := Control.new()

class Uni extends RefCounted:
	var tick := 0
	var g := Galaxy.new(777, 100)
	func gal(): return g
	func body_name(id: int) -> String: return "Planet %d" % id

## The two planets of the flight are painted by workers while the ship starts: the sky opens without a stop.
func scene_test_space_flight_planets_ahead(t) -> void:
	var f := FlightScreen.new()
	var hud := Hud.new()
	t.root.add_child(hud.root)
	t.root.add_child(f)
	f.setup(hud)
	var uni := Uni.new()
	var r := {"id": 1, "name": "Ship", "phase": 1, "from": 0, "to": 1, "start": 0, "end": 3000}
	Art._cache.clear()
	var tries := 0
	var most := 0
	while tries < 400 and Art._cache.size() < 4:
		f.show_flight(uni, r, true, 3.0)
		most = maxi(most, Art._works.size())
		OS.delay_msec(10)
		tries += 1
	t.check(not f.is_open() and Art._cache.size() == 4, "painted before the sky opens: %d of 4" % Art._cache.size())
	t.check(most == 1, "one worker at a time: %d" % most)
	uni.tick = 91
	f.show_flight(uni, r, true, 3.0)
	t.check(f.is_open() and Art._works.is_empty(), "then it opens, and nobody paints any more")
	for id in [0, 1]:
		var b := uni.g.body(id)
		for px: int in [FlightScreen.BIG_R, FlightScreen.SMALL_R]:
			var im: Image = Art.planet(b, px).get_image()
			t.check(Art._cache.size() == 4 and im.get_data() == Art._planet_image(b, px).get_data(), "planet %d at %d: the same picture" % [id, px])
	Art.ahead(uni.g.body(2), FlightScreen.BIG_R)
	t.check(Art.planet(uni.g.body(2), FlightScreen.BIG_R) != null and Art._works.is_empty(), "asked for too early: it waits for the worker")
	f.free()
	hud.root.free()

## The game is closed while a worker still paints a planet: the screen that asked for it waits for him when it goes. A
## worker that outlives the scripts it runs took the whole program down (a crash after the window was shut).
func scene_test_space_planets_no_worker_left_behind(t) -> void:
	var g := Galaxy.new(777, 100)
	for screen: Script in [FlightScreen, OrbitView]:
		var at := screen.resource_path.get_file()
		Art._cache.clear()
		var f: Node = screen.new()
		t.root.add_child(f)
		Art.ahead(g.body(3), OrbitView.PLANET_R)
		t.check(Art._works.size() == 1, "%s: a worker paints" % at)
		f.free()
		t.check(Art._works.is_empty(), "%s is gone, and a worker still paints for it" % at)
		Art.planet(g.body(3), OrbitView.PLANET_R)       # (whatever the screen did: nothing is left for the next test)
		t.check(Art._works.is_empty(), "%s: nobody paints any more" % at)

## A ship over a full town says why it waits; it can only be sent back when the sim lets it go.
func test_space_map_full_town(t) -> void:
	var r := {"name": "Ship 1", "phase": 2, "pad": -1, "start": 0, "end": 10, "full": false}
	t.check(SpaceMap.ship_do(r) == "Pick a place" and SpaceMap.ship_line(r, "Vela", 20).contains("Pick a place"), SpaceMap.ship_line(r, "Vela", 20))
	t.check(SpaceMap.ship_do(r.merged({"phase": 1}, true)) == "Change place", "on the way his place can still be changed")
	r.full = true
	t.check(SpaceMap.ship_line(r, "Vela", 20).contains("Vela because the town there is full"), SpaceMap.ship_line(r, "Vela", 20))
	t.check(SpaceMap.ship_do(r) == "", "no button while it cannot go")
	r["can_go"] = true
	t.check(SpaceMap.ship_do(r) == "Send it back", SpaceMap.ship_do(r))
	r.merge({"full": false, "held": 250}, true)      # told to land out of a fight: it has a place, and waits for its time
	t.check(SpaceMap.ship_line(r, "Vela", 20) == "Ship 1 lands on Vela in 9 s. Until then it can be shot at.", SpaceMap.ship_line(r, "Vela", 20))
	t.check(SpaceMap.ship_do(r) == "Change place", SpaceMap.ship_do(r))

## No place can take a ship whose town is gone when nobody aboard can build a new one: no "Pick a place", but why and back.
func test_space_map_town_gone(t) -> void:
	var r := {"name": "Ship 1", "phase": 2, "pad": -1, "start": 0, "end": 10, "full": false, "no_town": true, "can_go": true}
	var said := SpaceMap.ship_line(r, "Vela", 20)
	t.check(said.contains("nobody aboard can build a new one") and not said.contains("Pick"), said)
	t.check(SpaceMap.ship_do(r) == "Send it back", SpaceMap.ship_do(r))

## Where to land: the window is open before its planet is made, then the places of good_spots() come in, in its order.
func scene_test_space_landing_places_come_in(t) -> void:
	var g := F._game()
	var u = g[0]
	var to: int = g[2]
	var was := JSON.stringify(u.to_dict())
	var pk := LandingPicker.new()
	t.root.add_child(pk)
	pk._process(0.016)                           # Godot does this to a window nobody has opened yet
	t.check(not pk.looking() and pk.spots.is_empty(), "a window that is not open looks for nothing")
	var find := LandingSearch.new(u, to, 0)
	var ask := func(x: int, y: int) -> String: return u.landing(to, x, y)
	var what := {"to": to, "planet": "There"}
	pk.open(what, find, null, ask, [])
	t.check(pk.is_open() and pk.looking() and not u._looks.has(to), "open, and the planet is not made yet")
	t.check(pk.none_lbl.visible and pk.none_lbl.text == LandingPicker.LOOKING and pk.ok_btn.disabled, "it says that it looks")
	pk.pick(Vector2i(100, 100))
	t.check(pk.spot == LandingPicker.HAND and not u._looks.has(to), "a click before there is ground picks nothing")
	pk.close()
	pk.open(what, find, null, ask, [])           # closed and opened again: the same search goes on
	var most := 0
	var tries := 0
	while pk.looking() and tries < 3000:
		var n := pk.spots.size()
		pk._process(0.016)
		most = maxi(most, pk.spots.size() - n)
		tries += 1
		OS.delay_msec(10)
	t.check(not pk.looking() and most == 1, "they come in one by one (%d at once)" % most)
	var want: Array = F._game()[0].good_spots(to, 0)
	t.check(want.size() > 1 and pk.spots == want, "the same places in the same order: %s, %s" % [pk.spots, want])
	t.check(pk.spot == want[0] and pk.why == "" and not pk.ok_btn.disabled and not pk.none_lbl.visible, "the first one is picked")
	pk.close()
	pk.open({"to": to, "planet": "There", "at": want[1]}, LandingSearch.new(u, to, 0), null, ask, [])
	for i in 8:
		pk._process(0.016)
	t.check(pk.spots == want and pk.spot == want[1], "asked again: the place picked before stays picked")
	pk.free()
	t.check(JSON.stringify(u.to_dict()) == was, "the game is as it was")

## A planet that sleeps: my own town's places, and for somebody without a town there the ones round the planet.
func test_space_landing_search_asleep(t) -> void:
	var g := RestTest._away()
	var u = g[0]
	var to: int = g[1]
	RestTest._steps(u, RestTest.Rest.LOOK)
	t.check(u.asleep(to), "setup: it sleeps")
	for pid in 2:
		u._looks.erase(to)
		var find := LandingSearch.new(u, to, pid)
		t.check(find.waits() and not u._looks.has(to), "a worker reads it")
		var tries := 0
		while not find.done and tries < 3000:
			find.step()
			tries += 1
			OS.delay_msec(10)
		u._looks.erase(to)
		t.check(not find.spots.is_empty() and find.spots == u.good_spots(to, pid), "player %d: %s" % [pid, find.spots])

# --- The line about a landing ------------------------------------------------------------------------------------------

## What game/space_ui.gd asks of the game, without a game: nearly every part is this one object.
class Around:
	extends RefCounted
	var me := 0
	var tick := 0
	var selected_id := 0
	var at := -1                                 # uni.where(me)
	var row := {"id": 1, "phase": 1, "from": 0, "to": 1, "start": 0, "end": 900, "hero": true, "people": 0, "soldiers": 0,
		"goods": [[6, 30]], "route": {}}
	var rows := [1]
	var bodies := {}
	var colony = null
	var visible := false
	var box_waits := false
	var turns := false
	var rides := false
	var aboard := true
	var said: Array = []
	var uni: Around
	var fleet: Around
	var hud: Around
	var hud_survival: Around
	var map_view: Around
	var away_card: Around
	func where(_p): return at
	func ship(_id): return row
	func ships(_p): return [row] if not rows.is_empty() else []
	func planets_of(_p): return [0]
	func body_name(_b): return "There"
	func has_away(): return false
	func has_others(): return false
	func player(_p): return self
	func my_colony(): return null
	func toast(m, _parts, _ms): said.append(m)
	func is_open(): return false
	func body(): return maxi(at, 0)
	func turning(): return turns
	func riding(): return rides
	func flies(): return aboard
	func look(): pass
	func aside(_on): pass
	func _modal(): return false

## No flight is on the screen. (Not "Sky": Godot has a class of that name.)
class NoFlight:
	extends RefCounted
	var ship := {}
	func is_open(): return false
	func landed(): pass
	func reset(): pass
	func show_flight(_u, _s, _on, _away, _there): pass

## "Your new town is full" waits until I see the ground there, and comes once. And a ship that is used up when it lands
## leaves nothing behind that waits.
func test_space_landing_line_when_i_see_it(t) -> void:
	var a := Around.new()
	a.colony = Around.new()
	for k in ["uni", "fleet", "hud", "hud_survival", "map_view", "away_card"]:
		a.set(k, a)
	var ui = SpaceUi.new()
	ui.main = a
	for k in ["view", "load_screen", "route_screen", "space_map", "card", "away", "ships"]:
		ui.set(k, a)
	ui.flight = NoFlight.new()
	ui._watched = 1
	ui.refresh()
	a.bodies = {1: a}
	a.row = a.row.merged({"phase": 0, "from": 1}, true)
	a.at = 1
	ui.refresh()
	t.check(a.said.is_empty() and a.box_waits, "down, and my eyes are not there yet: nothing is said %s" % [a.said])
	a.aboard = false
	a.turns = true
	ui.refresh()
	t.check(a.said.is_empty() and a.box_waits, "the screen is dark: nothing is said %s" % [a.said])
	a.turns = false
	a.rides = true
	ui.refresh()
	t.check(a.said.is_empty(), "the ship still smokes: nothing is said %s" % [a.said])
	a.rides = false
	for i in 3:
		ui.refresh()
	t.check(a.said == [SpaceUi.NEW_FULL % ["There", 30]], "then it is said, once: %s" % [a.said])
	ui._watched = 2                              # I looked at home when this one came down there, empty
	a.at = 0
	a.rows = []
	for i in 2:
		ui.refresh()
	t.check(not a.box_waits and ui._watched == 0, "the ship is gone: the red storage box may come again")
	for k in ["uni", "fleet", "hud", "hud_survival", "map_view", "colony", "away_card"]:
		a.set(k, null)                           # it holds itself
	a.bodies = {}
	ui.free()
