extends RefCounted
## civs-b2: finds the way a deal's courier goes from my colony to another one, and keeps it. One finder serves the
## whole Diplomacy desk: the deal form (offer, counter) and the Accept button of an offer ask it with `ask`, the desk
## steps the search 2 ms a frame while one runs (`busy`) and nothing at all otherwise.
##
## The search itself is the letter's own: CourierRoute.Job on foot, the water route for a barge or a ship, and the
## berth-to-berth flight for a plane. The sim checks every route again; `words` puts its refusal and a search that is
## still running into one line.

const CourierRoute = preload("res://sim/courier_route.gd")
const DT = preload("res://sim/transport/defs_transport.gd")
const Lines = preload("res://sim/transport/lines.gd")
const AirRoute = preload("res://sim/transport/air_route.gd")
const Transport = preload("res://sim/transport/transport.gd")
const Letters = preload("res://sim/letters.gd")
const LettersView = preload("res://ui/letters/letters_view.gd")
const WATER_ROUTE := "res://sim/transport/water_route.gd"

const STEP_US := 2000
const FINDING := 0
const OK := 1
const BAD := 2
const MODES := [DT.M_FOOT, DT.M_BARGE, DT.M_SHIP, DT.M_PLANE]
const MODE_NAMES := ["On foot", "Barge", "Ship", "Plane"]

var job_fn: Callable          # tests: (world, from, to) -> job
var plan_fn: Callable         # tests: (world, from, to, deep, range) -> plan
var searches := 0             # tests: searches started
var _done := {}               # key -> way (with the map it was found on: `_map_stamp`)
var _run = null               # the search on now
var _run_key := ""
var _run_mode := 0
var _run_stamp: Array = []    # the map when that search started
var _run_asked := 0           # msec: when the search on now was last asked for
var _run_from := 0            # msec: when it started
var _world = null

func clear() -> void:
	_done = {}
	drop()

## Stops the search on now (another player or way was picked: the next one asked for starts at once).
func drop() -> void:
	_run = null
	_run_key = ""

## The road found no longer stands (the sim refuses it): forget it, the next `ask` looks again. True = it was so.
func stale(way: Dictionary, why: String, who: String) -> bool:
	if int(way.get("st", BAD)) != OK or why == "" or not _is_road(way, why, who):
		return false
	clear()
	return true

## Lane nits-2: what the map was like, in two numbers: how many buildings came or went, and edits that change water or
## where one can walk. Same numbers = no road can have changed.
func _map_stamp() -> Array:
	var chg = _world.get("chg") if _world != null else null
	if chg == null:
		return [0, 0]
	return [int(_world.chg_base) + (chg as Array).size(), int(_world.water_ver) + int(_world.pass_ver)]

## True while the way `got` still stands. Looked at only after the map changed. On foot the host's own road check says it
## (the sim's refusal knows nothing of buildings: a road through one was refused at every press). Bridges and other
## edits of the ground can also open or close a way on water, or one there was no way at all before: those are searched
## again. So is a missing way on foot once a building went (it may have closed the road); a new building opens none.
func _stands(got: Dictionary, mode: int, from: Vector2i) -> bool:
	var now := _map_stamp()
	var was: Array = got.map
	if now == was:
		return true
	got.map = now
	if mode == DT.M_FOOT:
		if int(got.st) == OK:
			return CourierRoute.land_ok(_world, from, String(got.route)) == ""
		return now[1] == was[1] and not _gone_since(int(was[0]))
	return now[1] == was[1]

## True when a building went after change number `n`, or when the world's log no longer goes back that far.
func _gone_since(n: int) -> bool:
	var at := n - int(_world.chg_base)
	if at < 0:
		return true
	for i in range(at, (_world.chg as Array).size()):
		if not bool(_world.chg[i][4]):
			return true
	return false

func busy() -> bool:
	return _run != null

## The way from `me` to `to` by `mode`: {st, mode (picked), foot (it walks), route, pts, secs, fuel, why, no_port, secs_on}.
## st FINDING starts the search if none is on; secs_on = how long it runs (-1: another one goes first). `why` is set when the search failed.
func ask(sim, me: int, to: int, mode: int) -> Dictionary:
	var way := {"st": BAD, "mode": mode, "foot": mode == DT.M_FOOT, "route": "", "pts": [], "secs": 0.0, "fuel": 0, "why": "", "no_port": "", "secs_on": 0}
	if sim == null or not LettersView.player_ok(sim, me) or not LettersView.player_ok(sim, to) \
			or sim.players[me].colony == null or sim.players[to].colony == null:
		return way
	_world = sim.get("world")
	var a: Vector2i = sim.players[me].colony.home
	var b: Vector2i = sim.players[to].colony.home
	if mode != DT.M_FOOT:
		var pp := ports(sim, me, to, mode)
		if pp[0] == 0:
			return way                     # the sim says it: no port of mine
		if pp[1] == 0:
			way.foot = true                # their side has no port of the kind: it walks
			way.no_port = Letters.their_port_text(Letters.who(sim.players[to]), mode)
		else:
			a = sim.transport.port(pp[0]).berth
			b = sim.transport.port(pp[1]).berth
			if mode == DT.M_PLANE:
				var air: Array = AirRoute.route(a, b)
				way.st = OK
				way.secs = float(Transport.letter_ticks(mode, air)) / LettersView.TPS
				way.fuel = Letters.fuel_for(mode, air)
				return way
	var eff := DT.M_FOOT if bool(way.foot) else mode
	var key := "%d|%s|%s" % [eff, a, b]
	if _done.has(key) and not _stands(_done[key], eff, a):
		_done.erase(key)
	if _done.has(key):
		var got: Dictionary = _done[key]
		for k in ["st", "route", "pts", "secs"]:
			way[k] = got[k]
		if int(got.st) == BAD:
			way.why = LettersView.no_route_text(Letters.who(sim.players[to]), int(got.rc)) if eff == DT.M_FOOT \
				else Letters.route_text(int(got.rc), eff)
		return way
	way.st = FINDING
	var now := Time.get_ticks_msec()
	if _run_key == key:
		_run_asked = now
	elif _run == null or now - _run_asked > 1500:      # two offers on screen ask in turn: one search after the other
		_run_asked = now
		_start(key, eff, a, b)
	way.secs_on = (now - _run_from) / 1000 if _run_key == key else -1
	return way

## [my port id, their port id] of the kind `mode` needs (0 = none).
static func ports(sim, me: int, to: int, mode: int) -> Array:
	var tr = sim.get("transport") if sim != null else null
	if tr == null or mode == DT.M_FOOT:
		return [0, 0]
	var kinds := DT.mode_ports(mode)
	return [int(tr._first_port(me, kinds)), int(tr._first_port(to, kinds)) if to >= 0 else 0]

func _start(key: String, mode: int, a: Vector2i, b: Vector2i) -> void:
	_run_key = key
	_run_mode = mode
	_run_stamp = _map_stamp()
	_run_from = Time.get_ticks_msec()
	searches += 1
	if mode == DT.M_FOOT:
		_run = job_fn.call(_world, a, b) if job_fn.is_valid() else CourierRoute.Job.new(_world, a, b)
		return
	var vd := DT.vdef(int(DT.MODE_VESSEL[mode]))
	var deep := bool(vd.get("deep", false))
	var rng := int(vd.get("range", 0))
	_run = plan_fn.call(_world, a, b, deep, rng) if plan_fn.is_valid() else load(WATER_ROUTE).new(_world, a, b, deep, rng)

## One step of the search. True = it finished in this call (what is on screen may change).
func step() -> bool:
	if _run == null:
		return false
	if not bool(_run.step(STEP_US)):
		return false
	var got := {"st": BAD, "route": "", "pts": [], "secs": 0.0, "rc": 0, "map": _run_stamp}
	if _run_mode == DT.M_FOOT:
		var keys: PackedInt32Array = _run.keys
		if keys.size() >= 2:
			got.st = OK
			got.route = CourierRoute.encode(keys)
			got.secs = LettersView.route_secs(_world, keys)
		else:
			var rc = _run.get("reason")
			got.rc = CourierRoute.R_NONE if rc == null or int(rc) == CourierRoute.R_OK else int(rc)
	else:
		got.rc = int(_run.reason)
		if int(got.rc) == Lines.R_OK:
			got.pts = (_run.result as Array).duplicate()
			if (got.pts as Array).size() >= 2:
				got.st = OK
				got.secs = float(Transport.letter_ticks(_run_mode, got.pts)) / LettersView.TPS
			else:
				got.pts = []
				got.rc = Lines.R_NO_WATER
	_done[_run_key] = got
	_run = null
	_run_key = ""
	return true

## The line beside a greyed button. `why` is the sim's own refusal, asked with what `way` holds so far. A refusal that
## only says the road is missing means "wait" while the search runs, and the search's finer reason once it failed.
## Returns [text, waiting].
static func words(way: Dictionary, why: String, who: String) -> Array:
	if why == "" or int(way.st) == OK or not _is_road(way, why, who):
		return [why, false]
	if int(way.st) == FINDING:
		var n := int(way.get("secs_on", 0))
		return ["Finding the way to %s's colony..." % who
			+ (" %d s so far" % n if n > 0 else (" Another search goes first." if n < 0 else "")), true]
	if String(way.why) == "":
		return [why, false]
	return [(String(way.no_port) + " " if way.no_port != "" else "") + String(way.why), false]

## The sim says no land way to `who` (all it can say about an offer sent with no road).
static func is_foot_road(why: String, who: String) -> bool:
	return why.ends_with(Letters.no_land_text(who))

static func _is_road(way: Dictionary, why: String, who: String) -> bool:
	if bool(way.foot):
		return is_foot_road(why, who)
	return why == Letters.route_text(Lines.R_TAMPERED, int(way.mode))

## "The trip takes about 10 game hours on foot." / "... by barge." ("" = the way is not known).
static func trip_text(way: Dictionary) -> String:
	if int(way.st) != OK:
		return ""
	var t: String = LettersView.travel_text(float(way.secs))
	return "The trip takes %s %s." % [t, "on foot" if bool(way.foot) else "by " + Letters.mode_word(int(way.mode))]

## Fills a "Send by" picker: a mode whose port I don't own is greyed, with the sim's words as its tooltip.
static func fill_modes(o: OptionButton, sim, me: int, mode: int) -> void:
	if o.item_count == 0:
		for n in MODE_NAMES:
			o.add_item(n)
	for i in MODES.size():
		var m: int = MODES[i]
		var has: bool = m == DT.M_FOOT or int(ports(sim, me, -1, m)[0]) != 0
		o.set_item_disabled(i, not has)
		o.set_item_tooltip(i, "" if has else Letters.no_port_text(m))
	o.select(MODES.find(mode))
