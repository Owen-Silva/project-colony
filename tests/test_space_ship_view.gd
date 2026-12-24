extends RefCounted
## SPACE: ships in the world I see (game/ship_view.gd): rocket, fighter and platform stand in the open, go up into orbit and
## come down, each with its own picture, fire, height and place to press. The sim behind it is a real one.

const Defs = preload("res://sim/defs.gd")
const Commands = preload("res://sim/commands.gd")
const Flights = preload("res://sim/space/flights.gd")
const ShipView = preload("res://game/ship_view.gd")
const SpaceView = preload("res://game/space_view.gd")
const C = preload("res://tests/test_orbit_craft.gd")
const F = preload("res://tests/test_space_flights.gd")
const R = preload("res://tests/test_space_rest.gd")
const V = preload("res://tests/test_space_view.gd")
const Rig = preload("res://tests/test_space_pad.gd")

class Ui extends RefCounted:
	var at := 0
	func here() -> int:
		return at

## As much of game/main.gd as the view asks for.
class Main extends RefCounted:
	var sim
	var uni
	var me := 0
	var space_ui := Ui.new()
	var colony_view
	var camera := Node2D.new()
	var zoom := 1.0
	func screen_center() -> Vector2:
		return Vector2.ZERO

static func _see(u) -> Array:
	var m := Main.new()
	m.uni = u
	m.sim = u.home
	m.colony_view = V._view(u.home)
	return [m, ShipView.new(m)]

static func _shut(m: Main, view) -> void:
	view.reset()
	m.camera.free()
	V._drop(m.colony_view)

static func _name(kind: int) -> String:
	return SpaceView.SHIPS[kind][0]

func test_ship_view_each_kind_goes_up(t) -> void:
	for kind in 3:
		var g := C._game(kind)
		var u = g[0]
		var n := _name(kind)
		var see := _see(u)
		var view = see[1]
		var id := int(Flights._on_pad(u, 0, u.HOME, g[1]).id)
		view.step(1.0)
		t.check(not view.busy(), "%s: on its pad it is the pad's picture" % n)
		C._order_up(u, g[1], u.HOME)
		R._steps(u, 60)
		view.step(1.0)
		var r: Dictionary = view._v.get(id, {})
		t.check(not r.is_empty() and r.mode == ShipView.UP, "%s: 2 seconds later it goes up" % n)
		if r.is_empty():
			_shut(see[0], view)
			continue
		t.check(r.rocket.get_meta("n") == n and r.shadow.get_meta("n") == n + ".shadow", "%s goes up as %s, shadow %s"
			% [n, r.rocket.get_meta("n"), r.shadow.get_meta("n")])
		var w := int(r.flame.region_rect.size.x)
		var full: int = r.flame.texture.get_width()
		t.check(r.flame.visible and w == (full if kind == 0 else 32), "%s: its fire is %d px wide" % [n, w])
		t.check(int(r.flame.region_rect.position.x) * 2 + w == full and int(r.flame.offset.x) * 2 + w == 0, "%s: fire from the middle" % n)
		var high: float = view._foot(r.p).y - 56 - view.ride_spot(id).at.y
		t.check(absf(high - [98, 44, 40][kind]) < 0.1, "%s: my eyes rest on its middle, %.1f px over its foot" % [n, high])
		R._steps(u, 210)
		view.step(1.0)
		t.check(view._v.has(id) and view._v[id].mode == ShipView.UP, "%s: nearly up there, and it does not come down again" % n)
		R._steps(u, 35)
		view.step(1.0)
		t.check(int(u.fleet.ship(id).ph) == C.Ships.Ph.ORBIT and not view.busy(), "%s: in orbit it is out of sight" % n)
		_shut(see[0], view)

## Up with nobody aboard and nothing loaded: the ship has no row before the order, only the pad knew it. It is seen all the
## same, from its own pad and not from one that emptied before.
func test_ship_view_an_empty_one_goes_up(t) -> void:
	for kind in 3:
		var g := C._game(kind)
		var u = g[0]
		var n := _name(kind)
		var see := _see(u)
		var view = see[1]
		var cv = see[0].colony_view
		var b: Dictionary = Rig._pad(u.home)
		cv._update_building(b)
		t.check(u.fleet.rows.is_empty(), "%s: nobody loaded it" % n)
		R._steps(u, 100)                 # a world old enough for a pad that emptied before the order (below)
		C._order_up(u, g[1], u.HOME)
		R._steps(u, 3)
		cv._update_building(b)
		view.step(1.0)
		var id := int(u.fleet.rows[0].id)
		t.check(view._v.has(id) and view._v[id].mode == ShipView.UP and view._v[id].rocket.get_meta("n") == n
			and int(view._v[id].p.pad.x) == int(b.x), "%s goes up from its pad" % n)
		# The next one leaves a pad I don't see here, and this pad has been empty for a while: no second launch from it.
		R._steps(u, 60)
		view.reset()
		view._from.clear()
		view.step(1.0)
		t.check(not view.busy(), "%s: a pad is good for one launch" % n)
		cv.space_view._pads[int(b.id)]["went"] = int(u.home.tick) - 70
		view.step(1.0)
		t.check(not view.busy(), "%s: nor from a pad that was empty before the order" % n)
		_shut(see[0], view)

## From over another planet into orbit over mine: nothing comes down here. And from orbit over mine to the other planet: no
## launch from the pad it left long ago.
func test_ship_view_orbit_is_not_the_ground(t) -> void:
	for kind in 2:
		var g := C._game(kind)
		var u = g[0]
		var n := _name(kind)
		var see := _see(u)
		var view = see[1]
		Rig._pad(u.home).erase("rk")     # room to land: nothing but the order keeps it up there
		var r := C._over(u, kind, g[2])
		var id := int(r.id)
		t.check(Flights.up(u, 0, Commands.orbit_go(0, id, u.HOME)) == "", "%s: off to orbit over home" % n)
		r.t1 = u.tick + 60
		view.step(1.0)
		t.check(not view.busy(), "%s: 2 seconds before it is there, nothing lands" % n)
		r.erase("stay")                  # the same flight, only that it lands
		view.step(1.0)
		t.check(view._v.has(id) and view._v[id].mode == ShipView.DOWN and view._v[id].rocket.get_meta("n") == n + ".down",
			"%s: one that does land comes down, as itself" % n)
		_shut(see[0], view)

		g = C._game(kind)
		u = g[0]
		see = _see(u)
		view = see[1]
		id = int(Flights._on_pad(u, 0, u.HOME, g[1]).id)
		view.step(1.0)
		C._order_up(u, g[1], u.HOME)
		R._steps(u, 305)
		view.step(1.0)
		t.check(Flights.up(u, 0, Commands.orbit_go(0, id, g[2])) == "", "%s: from orbit to the other planet" % n)
		R._steps(u, 30)
		view.step(1.0)
		t.check(not view.busy(), "%s: no launch from the pad it left before" % n)
		_shut(see[0], view)

func test_ship_view_each_kind_in_the_open(t) -> void:
	for kind in 3:
		var g := C._game(kind)
		var u = g[0]
		var n := _name(kind)
		var see := _see(u)
		var m: Main = see[0]
		var view = see[1]
		var r := Flights._on_pad(u, 0, u.HOME, g[1])
		var id := int(r.id)
		var at := C._home_spot(u)
		r["pad"] = -1
		r.at = [at.x, at.y]
		r.t1 = u.tick - 300
		view.step(1.0)
		var v: Dictionary = view._v.get(id, {})
		t.check(not v.is_empty() and v.mode == ShipView.STAND, "%s stands in the open" % n)
		if not v.is_empty():
			t.check(v.rocket.get_meta("n") == n + ".down" and v.shadow.get_meta("n") == n + ".down.shadow", "%s: its picture is %s"
				% [n, v.rocket.get_meta("n")])
			var foot: Vector2 = v.n.position
			m.camera.position = foot + Vector2(0, -30)
			t.check(view.at_screen(Vector2.ZERO) == id, "%s: a press on it finds it" % n)
			t.check((view.at_screen(Vector2(0, -90)) == id) == (kind == 0), "%s: 120 px up only the rocket is there" % n)
			t.check((view.at_screen(Vector2(34, 0)) == id) == (kind != 1), "%s: 34 px beside its middle the slim fighter is not" % n)
			m.me = 1
			t.check(view.at_screen(Vector2.ZERO) == 0, "%s: not mine, no panel" % n)
		_shut(m, view)
