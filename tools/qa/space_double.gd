extends "res://sim/space/universe.gd"
## TEST DOUBLE for the space screens (lane space-screens), never used by the game: a Universe that answers what
## sim/space/universe.gd still leaves open and runs the five space_* orders, all with the real rules (Ships, Manifest,
## Landing, Pad). tools/qa/space_flight_qa.gd puts it in place of main.uni. It goes when lane space-wire has the real ones.

const Defs = preload("res://sim/defs.gd")
const Landing = preload("res://sim/space/landing.gd")
const Pad = preload("res://sim/space/pad.gd")

var calls: Array = []       # every space order that came in: [type, "" or why it was refused]
var asleep_ids := {}        # body id -> true: planets the double calls asleep
var notes: Array = []       # what news() answers
var refuse := {}            # "launch" -> a sentence why_launch() answers
var _look := {}             # body id -> a Sim of a planet nobody has been to, only to ask Landing

static func install(main):
	var d = load("res://tools/qa/space_double.gd").new(main.uni.home)
	main.uni = d
	main.clock.sim = d
	return d

func _sim_of(id: int):
	if bodies.has(id):
		return bodies[id]
	if not _look.has(id):
		_look[id] = make_body(id)
	return _look[id]

func asleep(id: int) -> bool:
	return asleep_ids.has(id)

func planets_of(pid: int) -> Array:
	var out := super(pid)
	for id in asleep_ids:
		if not out.has(id):
			out.append(id)
	return out

func news(_pid: int) -> Array:
	return notes

func why_launch(_pid: int, pad: int, _to: int, body := HOME) -> String:
	if refuse.has("launch"):
		return refuse.launch
	for b in bodies[body].colony.buildings if bodies.has(body) else []:
		if int(b.id) == pad:
			return "" if Pad.state(b) == 3 else "The rocket is not ready."
	return "The launch pad is gone."

func landing(to: int, x: int, y: int, id := 0) -> String:
	var s = _sim_of(to)
	if s == null:
		return "Nobody can land there."
	if bodies.has(to) and id > 0:
		var r: Dictionary = fleet.ship(id)
		return Manifest.put_error(s, int(r.pid), r.load, Vector2i(x, y))
	var rep := Landing.report(s, x, y, null)
	return "" if rep.ok else String(rep.why)

func good_spots(to: int, _pid: int) -> Array:
	var s = _sim_of(to)
	var out: Array = []
	if s == null:
		return out
	for i in 5:
		var f := Landing.find(s.world, Defs.WORLD_W * i / 5 + 40, Defs.WORLD_H * (2 + i % 3) / 6)
		if f.spot.x >= 0 and not out.has(f.spot):
			out.append(f.spot)
	return out

# ---------------------------------------------------------------- the orders

func send(id: int, cmd: Dictionary) -> void:
	if not String(cmd.get("type", "")).begins_with("space_") or cmd.type == "space_rocket":
		super(id, cmd)
		return
	var why := _order(id, cmd, int(cmd.get("by", 0)))
	calls.append([String(cmd.type), why])
	if why != "":
		bodies[id].event(why, int(cmd.get("by", 0)))

func _standing(id: int, pid: int, pad: int) -> Dictionary:
	for r in fleet.rows:
		if int(r.ph) == 0 and int(r.pid) == pid and int(r.from) == id and int(r.get("pad", 0)) == pad:
			return r
	return {}

func _order(id: int, cmd: Dictionary, pid: int) -> String:
	var s = bodies[id]
	match String(cmd.type):
		"space_load":
			var r := _standing(id, pid, int(cmd.pad))
			if r.is_empty():
				r = fleet.ship(fleet.add(pid, 0, id, tick))
				r.pad = int(cmd.pad)
			var why := Manifest.load_ship(fleet, int(r.id), s, cmd.want)
			if why == "" and r.load.has("hero"):
				set_where(pid, -int(r.id))
			return why
		"space_unload":
			var r := _standing(id, pid, int(cmd.pad))
			if r.is_empty():
				return "There is no ship on that pad."
			var b: Dictionary = s.colony.building(int(cmd.pad))
			var why := Manifest.put(s, pid, r.load, Vector2i(int(b.x) + 2, int(b.y) + 6))
			set_where(pid, id)
			fleet.drop(int(r.id))
			return why
		"space_launch":
			var r := _standing(id, pid, int(cmd.pad))
			if r.is_empty():
				return Manifest.E_EMPTY
			var why: String = fleet.launch(int(r.id), int(cmd.to), tick, trip_ticks(id, int(cmd.to)))
			if why == "":
				fleet.choose(int(r.id), Vector2i(int(cmd.x), int(cmd.y)))
				Pad.take(s, s.colony.building(int(cmd.pad)))
			return why
		"space_land":
			return fleet.choose(int(cmd.ship), Vector2i(int(cmd.x), int(cmd.y)))
		"space_name":
			fleet.ship(int(cmd.ship)).name = String(cmd.name)
	return ""

func step() -> void:
	super()
	for r in fleet.rows.duplicate():
		if fleet.phase(r, tick) != 2 or fleet.spot(r).x < 0:
			continue
		var pid := int(r.pid)
		var hero: bool = r.load.has("hero")
		var why := Manifest.land_ship(fleet, int(r.id), open_body(int(r.to)), tick)
		calls.append(["landed", why])
		if why != "":
			r.at = []
			continue
		if hero:
			set_where(pid, int(r.to))
		fleet.drop(int(r.id))
