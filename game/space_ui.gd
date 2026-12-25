extends Node
## SPACE on my screen: the one owner of every space screen, so main.gd only asks this object.
##   the pad's buttons (ui/pad_panel.gd): Load -> ui/load_screen.gd, Where to -> the travel map (ui/space_map.gd) ->
##   ui/landing_picker.gd, Launch, Cargo route -> ui/route_screen.gd
##   the big map's "Space map" button: the same travel map, to look at
## The place to land is picked on this machine and kept in `picks` until the ship takes off: space_launch carries it.
## Everything about ships is asked from main.uni (sim/space/universe.gd): looks only. With no rocket pad, no ship and no
## second planet refresh() ends at its first line.

const LoadScreen = preload("res://ui/load_screen.gd")
const SpaceMap = preload("res://ui/space_map.gd")
const LandingPicker = preload("res://ui/landing_picker.gd")
const RouteScreen = preload("res://ui/route_screen.gd")
const StorageScreen = preload("res://ui/storage_screen.gd")
const Routes = preload("res://sim/space/routes.gd")
const LandingSearch = preload("res://game/landing_search.gd")
const DropSearch = preload("res://game/drop_search.gd")
const Commands = preload("res://sim/commands.gd")
const Manifest = preload("res://sim/space/manifest.gd")
const Pad = preload("res://sim/space/pad.gd")
const Flights = preload("res://sim/space/flights.gd")
const Ships = preload("res://sim/space/ship.gd")
const World = preload("res://sim/world.gd")
const MeView = preload("res://game/me_view.gd")
const PlanetView = preload("res://game/planet_view.gd")
const Defs = preload("res://sim/defs.gd")
const ShipCard = preload("res://ui/ship_card.gd")
const ShipView = preload("res://game/ship_view.gd")
const FlightScreen = preload("res://ui/flight_screen.gd")
const NapCard = preload("res://ui/nap_card.gd")
const OrbitView = preload("res://ui/orbit_view.gd")
const SurvivalHud = preload("res://ui/survival_hud.gd")
const Bake = preload("res://game/art/biome_bake.gd")
const HOME := 0
const ROUTE_FROM_HOME := "Start a route from your launch pad at home."
const PICK_FIRST := "Pick a place to land first. Press Where to."
const NO_PILOT := "No pilot is aboard. Press Load."
const NO_PLANET := "No planet near here has ground to land on."
const OWN_FUEL := "This ship still has fuel for one flight."
const UNLOAD_TIP := "Everyone and everything gets off the ship here. Goods storage has no room for stay on the ship."
const APART_TIP := " The empty ship has no fuel, so it is then taken apart and its parts go to storage."
const STAY := "You stay on %s."        # the question before a ship flies home without my hero
const STAY_WHY := "Another rocket has to come and get you."
const STAY_UP_WHY := "The ship has to land again to get you."      # before it goes up into orbit without him
const FULL_QUIET_MS := 180000         # a new town that starts full was told so in its own words: the red box waits
const SAY_MS := 7000
const NEW_FULL := "Your new town on %s is full. %d goods wait on the ship: build Storage, then take them off."
const NEW_FULL_ALL := "Your new town on %s is full. Build Storage first, then gather more."
const HINT_MS := 14000
# Said once ever, like the tall tower hint in game/levels_view.gd: key in the [hints] part of the UI preferences -> title, line.
const HINTS := {
	"space_pad": ["Rocketry is learned", "Next, build a launch pad."],
	"space_load": ["Your ship is here", "Right-click your ship to load it."],
	"space_unload": ["Your ship is here", "Right-click your ship to unload it."],
}
const NEED_FLIGHT := " The rocket on it needs Space flight too, so research that as well."
const WAITING_GOODS := "%d goods wait on the ship: your town on %s has no room for them."
const DROP_WAIT := 10 * Defs.TICK_RATE  # ticks: so long my eyes wait for an order to drop, and for me to be free after it

var main
var view                             # game/planet_view.gd: which planet I look at, and from where
var load_screen
var space_map
var route_screen                     # ui/route_screen.gd: a ship that keeps flying the same trip
var picker
var picks := {}                      # "body:pad" -> {"to", "spot": Vector2i, "line"}
var map_pad := 0                     # the pad the travel map was opened from (0 = from the big map, minus a ship's id = that ship)
var flight                           # ui/flight_screen.gd: my hero is on board
var orbit                            # ui/orbit_view.gd: the ships over one planet
var alarm                            # its card: somebody's ships attack mine or a town of mine
var card                             # ui/ship_card.gd: a ship of mine that stands in the open
var away                             # ui/nap_card.gd: "While you were away", for a town whose planet slept
var _watched := 0                    # my hero's flight: 1 = I saw it start, 2 = I am looking at where it lands
var ships                            # game/ship_view.gd: ships in the world

var _copy = null                     # my own look at a planet nobody is awake on: sim/world.gd, read only
var _copy_of := -1
var _trips := {}                     # my ships in the air: id -> [planet they fly to, I had a town there]
var _quiet := {}                     # body id -> msec until which the red storage box waits there
var _say := ""                       # a word about a landing, said when the ship is down and seen
var _drop := {}                      # soldiers of mine on their way down: ship, body, at, till (tick), fell
var _hinted := {}                    # hints that were said (or were found in the preferences): not looked up again
var _hint_up := ""                  # the hint card on the screen (a key of HINTS)
var _finds := {}                     # body id -> its good places (landing_search.gd) while the travel map or the picker is open

## The ground to pick a tile on when no good places are looked for (game/landing_search.gd has the same face).
class Ground:
	var world
	var spots: Array = []
	var done := true

	func _init(w) -> void:
		world = w

	func step() -> void:
		pass

static func attach(p_main) -> Node:
	var n: Node = load("res://game/space_ui.gd").new()
	n.name = "SpaceUi"
	n.main = p_main
	p_main.add_child(n)
	return n

func _ready() -> void:
	view = PlanetView.new()
	view.setup(main)
	add_child(view)
	load_screen = LoadScreen.new()
	add_child(load_screen)
	load_screen.command.connect(main._enqueue_ui_command)
	space_map = SpaceMap.new()
	space_map.name = "SpaceMap"
	add_child(space_map)
	space_map.place_pressed.connect(_pick_place)
	space_map.visit_pressed.connect(func(id: int): view.visit(id))
	route_screen = RouteScreen.new()
	add_child(route_screen)
	route_screen.command.connect(send_home)
	picker = LandingPicker.new()
	add_child(picker)
	picker.chosen.connect(_chosen)
	picker.found_world.connect(_paint_picked)
	space_map.ship_pressed.connect(_ship_do)
	ships = ShipView.new(main)
	flight = FlightScreen.new()
	add_child(flight)
	flight.setup(main.hud_colony)
	flight.goals_fn = func() -> Rect2: return main.hud._goal_cards_rect()
	flight.pick_pressed.connect(_ship_do)
	_add_orbit()
	for scr in [load_screen, space_map, picker, flight, route_screen, orbit]:
		var r: Control = scr.root
		r.visibility_changed.connect(func(): main.hud.status_off("space%d" % r.get_instance_id(), r.visible))
	# The dark after a flight goes on when the flight's own window is shut: the badge of speed and zoom waits for its end.
	flight.veil.visibility_changed.connect(func(): main.hud.status_off("flight_veil", flight.veil.visible))
	main.hud.more_screens = [load_screen, space_map, picker, route_screen]
	main.hud.alarm_screens = main.hud.more_screens + [orbit]
	var row = main.hud_colony.pad_row
	if row != null:
		row.flight_view = flight_view
		row.flight_pressed.connect(_flight)
	card = ShipCard.new()
	main.hud_colony.root.add_child(card)
	card.setup(main.hud_colony)
	card.row.flight_view = flight_view
	card.row.flight_pressed.connect(_flight)
	card.rename_pressed.connect(_rename)
	away = NapCard.new()
	main.hud_colony.root.add_child(away)
	away.setup(main.hud_colony)
	away.show_pressed.connect(func(id: int): view.visit(id))
	main.map_view.space_btn.pressed.connect(open_map)
	main.map_view.show_space = has_space
	banner(main.hud.army_banner)       # main._add_screens() made it before this object

func _add_orbit() -> void:
	orbit = OrbitView.new()
	add_child(orbit)
	orbit.command.connect(send_home)
	orbit.ask_wanted.connect(func(head: String, words: String, yes: String, go: Callable):
		main.mp_confirm.ask(head, words, yes, "Not now", go, Callable())
		main.mp_confirm.no_btn.grab_focus())
	orbit.spot_wanted.connect(_orbit_spot)
	orbit.up_wanted.connect(func(id: int, go: Callable):
		var r: Dictionary = main.uni.ship(id)
		if not r.is_empty():
			_ask_up_from(int(r["from"]), id, int(r.kind), int(r.pad), go))
	orbit.turn_pressed.connect(_turn_back)
	orbit.back_pressed.connect(orbit.close)
	orbit.close_pressed.connect(func():
		orbit.close()
		space_map.close())
	space_map.orbit_pressed.connect(open_orbit)
	space_map.covered = orbit.is_open
	flight.blocked_fn = _blockade
	flight.back_pressed.connect(_turn_back)
	flight.run_pressed.connect(func(id: int): orbit.run(id))
	alarm = OrbitView.Alarm.new()
	alarm.hud = main.hud
	main.hud.news_off = func() -> bool: return orbit.root.visible or picker.root.visible
	alarm.map_fn = func(): return main.minimap
	main.hud.root.add_child(alarm)
	alarm.show_orbit.connect(open_orbit)
	alarm.rang.connect(func(): main.ui_sound("bandit_shout"))

# ---------------------------------------------------------------- open and closed

func is_open() -> bool:
	return load_screen.is_open() or space_map.is_open() or picker.is_open() or flight.is_open() or route_screen.is_open() or orbit.is_open()

## Esc: the top one goes. false = none was open.
func escape() -> bool:
	for scr in [picker, orbit, route_screen, space_map, load_screen, flight]:
		if scr.is_open():
			scr.close()
			return true
	for c in [card, away]:
		if c.is_open():
			c.close()
			return true
	return false

## The tooltip over one of these screens goes; true = there was one. It would take the Esc that closes the screen (main.gd).
func drop_tooltip() -> bool:
	for scr in [picker, orbit, route_screen, space_map, load_screen, flight, card, away]:
		if scr.is_open() and StorageScreen.free_tooltip(StorageScreen.tooltip_in(scr)):
			return true
	return false

func close() -> void:
	while escape():
		pass

## Another world, or back at the title.
func reset() -> void:
	close()
	picks.clear()
	_copy = null
	_copy_of = -1
	_finds.clear()
	_trips.clear()
	_drop = {}
	_quiet.clear()
	_say = ""
	_hint_up = ""
	main.hud_survival.box_waits = false
	ships.reset()
	flight.reset()
	orbit.reset()
	alarm.tell([])
	away.reset()
	_watched = 0
	view.reset()

## Main's 4 times a second.
func refresh() -> void:
	if load_screen.is_open():
		if not _stands(load_screen.pad):
			load_screen.close()
		else:
			load_screen.refresh(main.uni, main.sim)
	if route_screen.is_open():
		if not route_screen.stands():
			route_screen.close()
		else:
			route_screen.refresh(main.uni)
	if space_map.is_open():
		space_map.set_travel(_travel())
	if card.is_open():
		var r: Dictionary = main.uni.ship(card.ship)
		if main.selected_id != 0 or r.is_empty() or int(r.phase) != 0 or int(r.pad) >= 0 or int(r["from"]) != here():
			card.close()
		else:
			card.show_ship(main.sim, r, main.uni.body_name(int(r["from"])))
	_orbits()
	_landings()
	var own: bool = main.hud_survival.away_card.visible   # one card at a time: my own absence first
	away.aside(own)
	if main.uni.has_others():
		away.look(main.uni.news(main.me), main.uni.tick, not own and not main._modal() and not main.map_view.visible, here())
	if view.turning():                    # the flight stays as it is until I see the other planet
		ships.look()
		return
	_drop_hint()
	_hints()
	if main.uni.fleet.rows.is_empty():
		_watched = 0                      # the ship that brought me is used up: its landing is over too
		if not flight.ship.is_empty():
			flight.reset()
		return
	ships.look()
	var at: int = main.uni.where(main.me)
	var mine: Dictionary = main.uni.ship(-at) if at < 0 else {}
	if at < 0:
		_watch(mine)
	else:
		_watched = 0
		flight.landed()
	flight.show_flight(main.uni, mine, not main._modal() and not main.map_view.visible, ShipView.LOOK_AWAY_S, _watched == 2)

# ---------------------------------------------------------------- ships in orbit

func open_orbit(body: int) -> void:
	main._release_hands()
	orbit.open(main.uni, main.me, body)

func _orbits() -> void:
	if orbit == null:                     # a SpaceUi without its screens (tests/test_space_map.gd)
		return
	orbit.refresh()
	var all: Array = []
	for r: Dictionary in main.uni.orbit_alarms(main.me):
		var t := OrbitView.alarm_text(r, orbit.DealWords.sim_name(main.uni.home, int(r.by)), main.uni.body_name(int(r.body)), main.uni.tick)
		if t != "":
			all.append([int(r.body), int(r.by), t])
	alarm.tell(all)
	_follow_drop()

## The ships that stand in the way of ship `id`, {} = none (ui/orbit_view.gd blockade()).
func _blockade(id: int) -> Dictionary:
	if not orbit.is_open():
		orbit.uni = main.uni
		orbit.me = main.me
	return orbit.blockade(id)

func _turn_back(id: int) -> void:
	var r: Dictionary = main.uni.ship(id)
	if not r.is_empty() and _can_go_back(r):
		_ask_stay(id, int(r.to), _back(r), func(): send_home(Commands.space_launch(main.uni.tick, -id, _back(r), -1, -1)))

## Drop, fire and land: the ground opens over the orbit and answers `done`. A shot is only possible near my own soldiers, so
## the view starts there and offers no landing places.
func _orbit_spot(what: Dictionary, check: Callable, done: Callable) -> void:
	var to := int(what.to)
	var drop: bool = not what.get("fire", false) and not what.get("land", false)
	what.merge({"planet": main.uni.body_name(to), "done": _dropped.bind(int(what.ship), to, done) if drop else done})
	if not what.get("fire", false):
		_open_picker(what, DropSearch.new(main.uni, to, main.me, _find(to)) if drop else _find(to), check)
		return
	what["no_list"] = true
	var s = main.uni.bodies.get(to)
	var drops = s.get("drops") if s != null else null
	for d: Dictionary in (drops.rows if drops != null and "rows" in drops else []):
		if int(d.pid) == main.me:
			what["centre"] = Vector2i(int(d.x), int(d.y))
			break
	_open_picker(what, Ground.new(ground_of(to)), check)

## The order to drop is out: my eyes go to that place once my soldiers stand there. A second drop takes over from the first.
func _dropped(at: Vector2i, ship: int, body: int, done: Callable) -> void:
	done.call(at)
	_drop = {"ship": ship, "body": body, "at": at, "till": int(main.uni.tick) + DROP_WAIT, "fell": false}
	Bake.preload_recipes()                # the ground there is painted while they fall

## Only when I still look at that planet, from above or from near. My eyes stay when my hero flies or stands there himself,
## when the soldiers could not land or fell with their ship, and when I am busy with something else.
func _follow_drop() -> void:
	if _drop.is_empty():
		return
	var uni = main.uni
	var to := int(_drop.body)
	var above: bool = orbit.is_open() and orbit.body == to
	var looks: bool = above or (not orbit.is_open() and here() == to)
	if uni.orbit.falls.any(func(f): return int(f.ship) == int(_drop.ship)):
		_drop.fell = true
		_drop.till = int(uni.tick) + DROP_WAIT
		if looks:
			_paint_ahead(to)
		return
	var hero: int = uni.where(main.me)
	var r: Dictionary = uni.ship(int(_drop.ship))
	if uni.tick > int(_drop.till) or hero < 0 or hero == to \
			or (_drop.fell and (not looks or r.is_empty() or int(r.soldiers) > 0)):
		_drop = {}
		return
	var busy: bool = picker.is_open() or load_screen.is_open() or main.mp_confirm.is_open() if above \
			else main._modal() or main.map_view.visible
	if not _drop.fell or busy or view.turning() or not uni.bodies.has(to):
		return
	var at: Vector2i = _drop.at
	_drop = {}
	if here() == to:
		orbit.close()
		space_map.close()
		main.close_map()
	view.watch(to, at)                    # another planet: the orbit stays on the screen until its ground is painted

## My hero flies: my eyes are at the pad when it starts, and where it comes down when it lands (a planet nobody is awake on
## has no ground to look at yet: ui/flight_screen.gd stays until he stands there).
func _watch(r: Dictionary) -> void:
	if r.is_empty() or int(r.phase) != 1:
		return
	var uni = main.uni
	if uni.tick - int(r.start) > ShipView.UP_S * Defs.TICK_RATE:
		_paint_ahead(int(r.to))
	if _watched == 0:
		_watched = 1
		Bake.preload_recipes()            # _paint_ahead needs them in a few seconds
		_pad_away()
		if int(r["from"]) == here() and uni.tick - int(r.start) < 60:
			var from: Vector2i = ships.tile_of(r)
			if from.x >= 0 and not _in_sight(from):
				view.look_at(from)
	elif _watched == 1 and int(r.end) - int(uni.tick) <= ShipView.TURN_S * Defs.TICK_RATE and uni.bodies.has(int(r.to)):
		var at: Vector2i = r.at if r.at.x >= 0 else Manifest.pad_at(uni.bodies[int(r.to)], main.me)
		if at.x >= 0:
			_watched = 2
			view.watch(int(r.to), at)     # once its ground is painted: the flight stays on the screen until then

## The ground, trees and rocks of the planet my hero flies to are painted on the way, on the worker threads: he steps out
## onto them, not into the loading screen. The planet I look at keeps its own pictures until then. Asking again is free.
func _paint_ahead(to: int) -> void:
	if to == here() or not main.chunks.async_bake or not Bake.recipes_ready() \
			or (main.chunks.bake_pending() and not flight.is_open()):
		return
	Bake.begin_for(ground_of(to))

## The planet in the landing window is painted while I look at it: its ground there gets its real colours, and the trip needs
## the pictures anyway. Once per opening; my own flight and the planet on the screen go first.
func _paint_picked(world) -> void:
	if main.uni.where(main.me) >= 0 and main.chunks.async_bake and Bake.recipes_ready() and not main.chunks.bake_pending():
		Bake.begin_for(world)

## What is left on a ship of mine that came down, in one line, once its landing is over. A new town that starts full gets
## this line and not the red box at once.
func _landings() -> void:
	var uni = main.uni
	var up := {}
	for r: Dictionary in uni.ships(main.me):
		var id := int(r.id)
		if int(r.phase) != 0:
			up[id] = _trips.get(id, [int(r.to), uni.planets_of(main.me).has(int(r.to))])
		elif _trips.has(id) and int(r["from"]) == int(_trips[id][0]):
			if int(r.route.get("on", 0)) == 0:   # a ship on a route unloads by itself
				_is_down(int(r["from"]), bool(_trips[id][1]), LoadScreen._count(_cargo(r)))
			_trips.erase(id)
	for id in _trips:
		if not up.has(id):
			_is_down(int(_trips[id][0]), bool(_trips[id][1]), 0)   # empty and out of fuel: it is no ship any more
	_trips = up
	# Until my eyes are on the ground there: said over the dark before it, the line was gone at once, because the town's own
	# "Your ship has landed." came after it.
	var busy := _busy()
	if _say != "" and not busy:
		main.hud.toast(_say, [], SAY_MS)
		_say = ""
	var till: int = _quiet.get(here(), 0)
	if till != 0 and not busy:
		var c = main.my_colony()
		if Time.get_ticks_msec() > till or (c != null and SurvivalHud.goods_room(c) > 0):
			_quiet.erase(here())
			till = 0
	main.hud_survival.box_waits = busy or till != 0

func _is_down(body: int, old: bool, left: int) -> void:
	var nm: String = main.uni.body_name(body)
	if old:
		if left > 0:
			_say = WAITING_GOODS % [left, nm]
		return
	var s = main.uni.bodies.get(body)
	var p = s.player(main.me) if s != null else null
	if p == null or p.colony == null:
		return
	if left > 0 or SurvivalHud.goods_room(p.colony) <= 0:
		_say = NEW_FULL % [nm, left] if left > 0 else NEW_FULL_ALL % nm
		_quiet[body] = Time.get_ticks_msec() + FULL_QUIET_MS

## A landing or a flight is on my screen: other words wait.
func _busy() -> bool:
	return view.riding() or _watched == 2 or view.turning() or (view.flies() and main.uni.where(main.me) >= 0)

## The next step, each said once: a launch pad after Rocketry, and the right click on my ship when I first stand beside one.
## Not beside the open panel of a building or a ship: it waits.
func _hints() -> void:
	if _hinted.size() == HINTS.size() or main._modal() or main.map_view.visible or _busy() or main.selected_id != 0 or card.is_open():
		return
	var at := here()
	if at == HOME:
		var c = main.my_colony() if not _hinted.has("space_pad") else null
		# `done`, not has(): a sandbox knows everything from the start and has nothing to be told.
		if c != null and c.tech.done.has("rocketry") and not _has_pad(c):
			_hint("space_pad", "" if c.tech.done.has("space_flight") else NEED_FLIGHT)
		return
	if main.uni.where(main.me) != at:
		return
	for r: Dictionary in main.uni.ships(main.me):
		if int(r.phase) == 0 and int(r.get("pad", 0)) < 0 and int(r["from"]) == at:
			_hint("space_load" if r.fuel else "space_unload")

static func _has_pad(c) -> bool:
	return c.buildings.any(func(b): return b.kind == Pad.KIND)

## The step is done (a launch pad stands, the ship's panel is open): its card goes, it would only stand before them.
func _drop_hint() -> void:
	if _hint_up == "":
		return
	var s = main.uni.bodies.get(HOME) if _hint_up == "space_pad" else null
	var p = s.player(main.me) if s != null else null
	if card.is_open() or (p != null and p.colony != null and _has_pad(p.colony)):
		main.hud.drop_notice(HINTS[_hint_up][0])
		_hint_up = ""

func _hint(key: String, more := "") -> void:
	if _hinted.has(key):
		return
	_hinted[key] = true
	var cf := ConfigFile.new()
	cf.load(main.prefs.path)
	if bool(cf.get_value("hints", key, false)):
		return
	cf.set_value("hints", key, true)
	cf.save(main.prefs.path)
	_hint_up = key
	main.hud.notice(HINTS[key][0], HINTS[key][1] + more, Color(0, 0, 0, 0), HINT_MS)

## A ship takes off: the panels about it have nothing left to say, and they would stand before it.
func _pad_away() -> void:
	card.close()
	var b = main.my_building(main.selected_id) if main.selected_id != 0 else null
	if b != null and b.kind == Pad.KIND:
		main.deselect()

func _in_sight(t: Vector2i) -> bool:
	var vs: Vector2 = main.get_viewport().get_visible_rect().size
	var d: Vector2 = (Vector2(t) * Defs.TILE_PX - Vector2(view.eye_x, view.eye_y)) * float(main.zoom)
	return absf(d.x) < vs.x * 0.35 and d.y > -vs.y * 0.1 and d.y < vs.y * 0.35

## Is there still something to load: the pad, or the ship that stands in the open (minus its id).
func _stands(pad: int) -> bool:
	return not _ship(pad).is_empty() if pad < 0 else main.my_building(pad) != null

# ---------------------------------------------------------------- a ship in the open

## The right mouse button on the world: my ship there opens its panel. false = no ship of mine under the mouse.
func press_ship(sp: Vector2) -> bool:
	var id: int = ships.at_screen(sp)
	if id == 0:
		return false
	open_ship(id)
	return true

func open_ship(id: int) -> void:
	var r: Dictionary = main.uni.ship(id)
	if r.is_empty():
		return
	main.deselect()
	card.show_ship(main.sim, r, main.uni.body_name(int(r["from"])))

## The ship card's title: the name window, and the sim says no when it was left empty.
func _rename() -> void:
	var id: int = card.ship
	var r: Dictionary = main.uni.ship(id)
	if r.is_empty():
		return
	main._release_hands()
	main.wp_dialog.open_name(main.sim, "Name of the ship", String(r.name), Flights.NAME_MAX,
		func(nm: String): send_home(Commands.space_name(main.uni.tick, id, nm)))
	# The mouse still rests on the title: its tip would come up over the window half a second later.
	card.title.tooltip_text = ""
	main.wp_dialog.closed.connect(func(): card.title.tooltip_text = card.RENAME_TIP, CONNECT_ONE_SHOT)

## The travel map's button behind a ship.
func _ship_do(id: int) -> void:
	var r: Dictionary = main.uni.ship(id)
	if r.is_empty():
		return
	if int(r.phase) == Ships.Ph.ORBIT or (int(r.phase) == Ships.Ph.WAITING and not _blockade(id).is_empty()):
		open_orbit(int(r.to))
		return
	if on_route(r):
		space_map.close()
		main.map_view.visible = false
		route_screen.open(main.uni, main.me, id, 0)
		return
	if int(r.phase) == 2:
		if not r.full and not r.no_town:
			pick_place(int(r.to), id)
		elif _can_go_back(r):
			_ask_stay(id, int(r.to), _back(r), func(): send_home(Commands.space_launch(main.uni.tick, -id, _back(r), -1, -1)))
		return
	if int(r.phase) == 1:
		pick_place(int(r.to), id)
		return
	space_map.close()
	main.map_view.visible = false
	if int(r["from"]) != here():
		view.show_at(int(r["from"]), r.at)
	elif main.hero_away():
		view.look_at(r.at)
	if here() == int(r["from"]):
		open_ship(id)

## It flies its route, or it stands on a pad with a route that is stopped: the travel map's button opens the route.
static func on_route(r: Dictionary) -> bool:
	return not r.route.is_empty() and (int(r.route.on) == 1 or (int(r.phase) == 0 and int(r.pad) > 0))

## Where a ship that waits over a full town, or where his town is gone, can go instead: back over the way it came.
func _back(r: Dictionary) -> int:
	return main.uni.target() if int(r.to) == HOME else HOME

func _can_go_back(r: Dictionary) -> bool:
	return main.uni.why_launch(main.me, -int(r.id), _back(r)) == ""

## Would my hero stay behind on planet `body` when ship `id` (0 = not loaded yet) leaves pad `pad`: he stands there, and no
## other ship of mine that can take him home does.
func _left_behind(id: int, body: int, pad: int) -> bool:
	if body == HOME or main.uni.where(main.me) != body:
		return false
	for r: Dictionary in main.uni.ships(main.me):
		if int(r.id) != id and int(r.phase) == 0 and int(r["from"]) == body and r.fuel and int(r.kind) != Ships.Kind.PLATFORM:
			return false
	var s = main.uni.bodies.get(body)
	var p = s.player(main.me) if s != null else null
	if p != null and p.colony != null:
		for b in p.colony.buildings:         # a rocket that was never loaded is no ship yet
			if b.kind == Pad.KIND and int(b.id) != pad and b.done and Pad.state(b) == Pad.READY and Pad.kind_of(b) != Ships.Kind.PLATFORM:
				return false
	return true

## Runs `go`, after a question when ship `id` flies to `to` and my hero stays behind. Enter is "Not now".
func _ask_stay(id: int, body: int, to: int, go: Callable, pad := 0) -> void:
	_ask_left(to == HOME and _left_behind(id, body, pad), body, STAY_WHY, "Launch anyway", go)

func _ask_left(left: bool, body: int, why: String, yes: String, go: Callable) -> void:
	if not left:
		go.call()
		return
	main.mp_confirm.ask(STAY % main.uni.body_name(body), why, yes, "Not now", go, Callable())
	main.mp_confirm.no_btn.grab_focus()

# ---------------------------------------------------------------- the pad

func here() -> int:
	return view.body()

## Where a ship from the planet on my screen goes: from home to the one planet in reach, from there back home.
func goal() -> int:
	return main.uni.target() if here() == HOME else HOME

## Where the ship of this pad is going to land: the place I chose, or on the way home my own free launch pad there.
func _pick(pad: int) -> Dictionary:
	var p: Dictionary = picks.get(_key(pad), {})
	if p.is_empty() and here() != HOME:
		var at := Manifest.pad_at(main.uni.home, main.me)
		if at.x >= 0:
			return {"to": HOME, "spot": at, "line": "on your launch pad."}
	return p

func _key(pad: int) -> String:
	return "%d:%d" % [here(), pad]

func _ship(pad: int) -> Dictionary:
	return LoadScreen.ship_on(main.uni, main.sim, main.me, pad)

static func _cargo(ship: Dictionary) -> Dictionary:
	var p := LoadScreen.nobody()
	if not ship.is_empty():
		p.hero = bool(ship.hero)
		p.people = int(ship.people)
		p.soldiers = int(ship.soldiers)
		p.men = p.soldiers
		for g in ship.goods:
			p.goods[int(g[0])] = int(p.goods.get(int(g[0]), 0)) + int(g[1])
	return p

## Is anybody or anything on this ship.
static func _carries(ship: Dictionary) -> bool:
	return not LoadScreen.empty(_cargo(ship))

## "" = the ship on this pad can be loaded and can fly (a full rocket, or one that landed here with fuel), else the sim's
## own reason.
func _can_fly(pad: int) -> String:
	return Flights.pad_error(main.uni, main.me, here(), pad)

## What the pad's panel says over and under its buttons, asked 4 times a second while the panel is open. While the ship
## flies its route by itself, nothing on it can be pressed by hand. "kind" = Ships.Kind: a platform takes nothing aboard
## and lands nowhere, and only a transport has a route.
func flight_view(sim, pad: int) -> Dictionary:
	var f := _flight_row(sim, pad)
	var ship := _ship(pad)
	var st: Array = Routes.state(main.uni, main.uni.fleet.ship(int(ship.id))) if not ship.is_empty() else ["", Routes.CALM]
	f["route"] = "Route: %s" % st[0] if st[0] != "" else ""
	f["stuck"] = st[1] == Routes.STUCK
	f["route_why"] = ROUTE_FROM_HOME if ship.is_empty() and here() != HOME else ""
	if not ship.is_empty() and int(ship.route.get("on", 0)) == 1:
		f.merge({"on": true, "info": "", "load_why": Routes.E_BUSY, "why": Routes.E_BUSY, "unload": ""}, true)
	f["kind"] = _kind(pad)
	# ORBIT: the Go up button beside them. The rules answer for it, as they do in the view of the orbit (ui/orbit_view.gd).
	f["up_why"] = main.uni.orbit_why(main.me, _up(pad))
	f["up_tip"] = "It goes up into orbit over %s. That takes 10 seconds." % main.uni.body_name(here())
	return f

## "on" = there is a ship to load, to launch or to unload.
func _flight_row(_sim, pad: int) -> Dictionary:
	var ship := _ship(pad)
	var shut := _can_fly(pad)
	var kind := _kind(pad)
	if kind == Ships.Kind.PLATFORM:
		return {"on": shut == "", "info": Flights.E_NO_CARGO, "load_why": Flights.E_PLATFORM, "why": Flights.E_PLATFORM, "unload": ""}
	var cargo := _cargo(ship)
	var words := Flights.E_FIGHTER if kind == Ships.Kind.FIGHTER and LoadScreen.empty(cargo) else LoadScreen.load_line(cargo)
	if shut != "" and not _carries(ship):
		return {"on": false, "info": words, "load_why": shut, "why": shut, "unload": ""}
	var pick := _pick(pad)
	if pad > 0 and shut == "" and _filling(pad):
		words = OWN_FUEL + "\n" + words
	if goal() >= 0 and not main.uni.planets_of(main.me).has(goal()):
		var over := LoadScreen.over_line(cargo)
		if over != "":
			words += "\n" + over
	if not pick.is_empty():
		words += "\nLanding on %s: %s" % [main.uni.body_name(pick.to), pick.line]
	return {"on": true, "info": words, "load_why": shut, "why": why_not(pad, ship, pick), "unload": _unload_tip(pad, ship)}

## The order that sends the ship of this pad into orbit over the planet on the screen.
func _up(pad: int) -> Dictionary:
	var cmd := Commands.orbit_up(main.uni.tick, pad, here())
	if here() != HOME:
		cmd["body"] = here()
	return cmd

## The same question before a ship goes up into orbit. It can land again where I have a town. A platform never could take
## him home: no question.
func _ask_up(pad: int) -> void:
	var body := here()
	if main.uni.orbit_why(main.me, _up(pad)) != "":
		return
	_ask_up_from(body, int(_ship(pad).get("id", 0)), _kind(pad), pad, _go_up.bind(pad, body))

func _ask_up_from(body: int, id: int, kind: int, pad: int, go: Callable) -> void:
	_ask_left(kind != Ships.Kind.PLATFORM and _left_behind(id, body, pad), body,
		STAY_UP_WHY if main.uni.population(main.me, body) >= 0 else STAY_WHY, "Go up anyway", go)

## `body`: the planet it was asked on, as in _launch.
func _go_up(pad: int, body: int) -> void:
	if here() != body:
		return
	var cmd := _up(pad)
	if main.uni.orbit_why(main.me, cmd) != "":
		return
	main._enqueue_ui_command(cmd)
	view.sent(int(_ship(pad).get("id", 0)))
	_pad_away()

## What stands on this pad: Ships.Kind.
func _kind(pad: int) -> int:
	return LoadScreen.kind_on(main.uni, main.sim, main.me, pad)

## "" = nothing to take off, else what Unload all does.
func _unload_tip(pad: int, ship: Dictionary) -> String:
	if not _carries(ship):
		return ""
	var r: Dictionary = main.uni.fleet.ship(int(ship.id))
	return UNLOAD_TIP + (APART_TIP if pad < 0 and int(r.get("fuel", 0)) == 0 and int(r.get("apart", 0)) == 0 else "")

## A ship stands on my pad while the next rocket's fuel goes in.
func _filling(pad: int) -> bool:
	var p = main.sim.player(main.me)
	var b = p.colony.building(pad) if p != null and p.colony != null else null
	return b != null and Pad.state(b) != Pad.READY

## "" = the ship can take off now, else the one thing to do first.
func why_not(pad: int, ship: Dictionary, pick: Dictionary) -> String:
	var kind := _kind(pad)
	if kind == Ships.Kind.PLATFORM:
		return Flights.E_PLATFORM
	var to := goal()
	if to < 0:
		return NO_PLANET
	var shut := _can_fly(pad)
	if shut != "":
		return shut
	if not _carries(ship):
		return NO_PILOT if kind == Ships.Kind.FIGHTER else Manifest.E_EMPTY
	if pick.is_empty() or int(pick.to) != to:
		return PICK_FIRST
	var why: String = main.uni.why_launch(main.me, pad, to, here())
	if why == "":
		why = main.uni.landing(to, pick.spot.x, pick.spot.y, int(ship.id))
	return why

func _flight(what: String, pad: int) -> void:
	match what:
		"route":
			main._release_hands()
			var of := int(_ship(pad).get("id", 0))
			if of > 0 or here() == HOME:
				route_screen.open(main.uni, main.me, of, maxi(pad, 0))
		"load":
			if _kind(pad) == Ships.Kind.PLATFORM:
				return
			main._release_hands()
			load_screen.open(main.uni, main.sim, main.me, pad, goal())
		"where":
			map_pad = pad
			_open_map()
		"unload":
			main._enqueue_ui_command(Commands.space_unload(main.sim.tick, pad))
		"launch":
			if why_not(pad, _ship(pad), _pick(pad)) == "":
				_ask_stay(int(_ship(pad).id), here(), goal(), _launch.bind(pad, here()), pad)
		"up":
			_ask_up(pad)

## `body`: the planet it was asked on. A question can stand for a while: everything is looked at again.
func _launch(pad: int, body: int) -> void:
	var pick := _pick(pad)
	if here() != body or why_not(pad, _ship(pad), pick) != "":
		return
	main._enqueue_ui_command(Commands.space_launch(main.sim.tick, pad, int(pick.to), pick.spot.x, pick.spot.y))
	picks.erase(_key(pad))
	view.sent(int(_ship(pad).id))
	_pad_away()

# ---------------------------------------------------------------- the travel map

## The card about armies at my town (ui/army_banner.gd) looks at every planet that is awake, not only at the one on
## screen, and its Show button turns my screen there first.
func banner(card_) -> void:
	card_.uni_fn = func(): return main.uni
	card_.turn_fn = func(id: int) -> bool:
		view.visit(id)
		return main.sim == main.uni.bodies.get(id)

## Is there anything to look at up there: a pad of mine, a ship of mine, a second planet.
func has_space() -> bool:
	if main.sim == null:
		return false
	if main.uni.has_others() or not main.uni.ships(main.me).is_empty():
		return true
	var c = main.my_colony()
	if c == null:
		return false
	for b in c.buildings:
		if b.kind == Pad.KIND and b.done:
			return true
	return false

## The big map's button.
func open_map() -> void:
	map_pad = 0
	_open_map()

func _open_map() -> void:
	main._release_hands()
	for id in _finds.keys():
		if not _finds[id].waits():
			_finds.erase(id)
	var uni = main.uni
	var bodies := {}
	for id in uni.planets_of(main.me):
		bodies[int(id)] = true
	if uni.target() >= 0:
		bodies[uni.target()] = true
	space_map.open_travel(uni.gal(), {"systems": {0: true}, "bodies": bodies}, uni.gal().body_name(HOME), _travel())

func _travel() -> Dictionary:
	var uni = main.uni
	var to := goal() if map_pad != 0 else int(uni.target())
	var pick: Dictionary = picks.get(_key(map_pad), {}) if map_pad != 0 else {}
	var rows: Array = uni.ships(main.me).filter(func(s): return int(s.phase) in [1, 2, 5] or (int(s.phase) == 0 and (int(s.pad) < 0 or not s.route.is_empty())))
	for r: Dictionary in rows:
		if int(r.phase) == Ships.Ph.WAITING:
			r["blocked"] = String(_blockade(int(r.id)).get("line", ""))
		if r.full or r.no_town:
			r["can_go"] = _can_go_back(r)
		if on_route(r):
			r["words"] = Routes.state(uni, uni.fleet.ship(int(r.id)))[0]
			r["route_to"] = int(uni.target())
	return {"target": to, "pad": map_pad != 0, "ships": rows,
		"mine": uni.planets_of(main.me), "here": here(), "tick": uni.tick,
		"trip": uni.trip_ticks(here() if map_pad != 0 else HOME, to) if to >= 0 else 0, "place": pick.get("line", "")}

# ---------------------------------------------------------------- the place to land

func _pick_place(to: int) -> void:
	pick_place(to, 0)

## `ship` > 0: a ship on its way there (its place is shown first), or one that waits above the planet for a place.
func pick_place(to: int, ship: int) -> void:
	var pick: Dictionary = picks.get(_key(map_pad), {}) if ship == 0 else {}
	var at: Vector2i = pick.spot if int(pick.get("to", -1)) == to else Vector2i(-1, -1)
	if ship > 0:
		at = main.uni.ship(ship).get("at", at)
	var of := ship if ship > 0 else (int(_ship(map_pad).get("id", 0)) if map_pad != 0 else 0)   # the one on my pad: what is aboard counts
	_open_picker({"to": to, "planet": main.uni.body_name(to), "ship": ship, "at": at}, _find(to),
		func(x: int, y: int) -> String: return main.uni.landing(to, x, y, of, main.me))

func _find(to: int):
	if not _finds.has(to):
		_finds[to] = LandingSearch.new(main.uni, to, main.me)
	return _finds[to]

func _open_picker(what: Dictionary, search, check: Callable) -> void:
	var uni = main.uni
	var to := int(what.to)
	var ex = null
	var towns: Array = []
	if uni.bodies.has(to):
		ex = MeView.explore(uni.bodies[to], main.me)
		var c = MeView.colony(uni.bodies[to], main.me)
		if c != null and not c.buildings.is_empty():
			towns.append(c.center(c.buildings[0]))
	picker.open(what, search, ex, check, towns)

## The ground of planet `id` to look at: the real one while it is awake, else the one the landing window
## had made, else a fresh copy from the galaxy's word.
func ground_of(id: int):
	var w = main.uni.look_world(id)
	if w != null:
		return w
	if _copy_of != id:
		var b: Dictionary = main.uni.gal().body(id)
		_copy = World.new.callv([b.seed, 2, PackedByteArray(), b.params])
		_copy_of = id
	return _copy

func _chosen(to: int, spot: Vector2i, line: String, ship: int) -> void:
	if ship > 0:
		send_home(Commands.space_land(main.uni.tick, ship, spot.x, spot.y))
	elif map_pad != 0:
		picks[_key(map_pad)] = {"to": to, "spot": spot, "line": line}
	space_map.close()

## A command about a ship: it always goes to the home planet's queue, whatever planet is on my screen.
func send_home(cmd: Dictionary) -> void:
	if main.me != 0 and main.uni.home.net_out == null:
		cmd["by"] = main.me
	main.uni.send(HOME, cmd)
