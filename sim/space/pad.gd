extends RefCounted
## The launch pad (Defs.BUILDINGS_SPACE) and the one rocket on it: ordering, building step by step, fuelling, and the
## rocket leaving or coming down. Static helpers; integers only, no RNG.
##
## All state is ONE key in the building's own row, there only while a rocket is on the pad (being built or whole):
##   b.rk = {"s": step (index into STEPS), "n": bundles finished in this step}
## and "k": what is being built (Ships.Kind) when it is no transport,
## and "own": 1 when it is a ship that landed here away from home: that one flies on without the pad (flights.gd).
## s = FUEL_STEP: built, being filled; s = STEPS.size(): ready. A world without a rocket never writes it, so saves and
## hashes stay as they were. A crew member at work holds one bundle of goods in its task (an ordinary "craft" task):
## dropped, the bundle goes back into the pad's own buffer (b.inp), so no good is ever taken twice.
##
## Stop (order off) works until the rocket is whole: goods not built in yet go back to storage, built-in goods are lost.
## Taking the pad down does the same and gives back the fuel in the tank. A pad destroyed takes everything with it.

const Defs = preload("res://sim/defs.gd")
const R = Defs.Res

const KIND := "launch_pad"
const TECH := "space_flight"
## Each step: "n" bundles, each of goods "in" ([[res, n], ...], all below Automation.in_cap) and "ticks" of one worker.
const STEPS := [
	{"name": "Frame", "in": [[R.STEEL, 4]], "n": 10, "ticks": 900},
	{"name": "Tanks", "in": [[R.ALLOY, 4]], "n": 10, "ticks": 900},
	{"name": "Engines", "in": [[R.ENGINE, 1], [R.STEEL, 1]], "n": 8, "ticks": 1200},
	{"name": "Controls", "in": [[R.ELECTRONICS, 3]], "n": 8, "ticks": 900},
	{"name": "Fuel", "in": [[R.FUEL, 5]], "n": 12, "ticks": 300},
]
const FUEL_STEP := 4
## The steps by Ships.Kind: always as many as STEPS, the fuel last (sim/power.gd counts on it).
const KINDS := [STEPS, [
	{"name": "Frame", "in": [[R.STEEL, 3]], "n": 10, "ticks": 900},
	{"name": "Tanks", "in": [[R.ALLOY, 3]], "n": 8, "ticks": 900},
	{"name": "Engines", "in": [[R.ENGINE, 1], [R.STEEL, 1]], "n": 8, "ticks": 1200},
	{"name": "Guns", "in": [[R.ELECTRONICS, 4], [R.STEEL, 2]], "n": 8, "ticks": 900},
	{"name": "Fuel", "in": [[R.FUEL, 5]], "n": 8, "ticks": 300},
], [
	{"name": "Frame", "in": [[R.STEEL, 5]], "n": 14, "ticks": 900},
	{"name": "Tanks", "in": [[R.ALLOY, 5]], "n": 14, "ticks": 900},
	{"name": "Engines", "in": [[R.ENGINE, 1], [R.STEEL, 1]], "n": 8, "ticks": 1200},
	{"name": "Guns", "in": [[R.ELECTRONICS, 5], [R.STEEL, 3]], "n": 12, "ticks": 900},
	{"name": "Fuel", "in": [[R.FUEL, 5]], "n": 12, "ticks": 300},
]]
const NAMES := ["Rocket", "Space fighter", "Platform"]
const PRESS := ["Load", "Load", "Go up"]           # the button that comes first when it is ready: a platform carries nothing
const IN_CAP := 10                                # goods of one kind the pad holds for the crew

const E_BAD := "That order makes no sense."

enum { EMPTY, BUILDING, FILLING, READY }

# --- What others ask ---------------------------------------------------------------------------------------------------

## What stands on this pad or is being built there (Ships.Kind). 0 on an empty pad too.
static func kind_of(b: Dictionary) -> int:
	return int(b.rk.get("k", 0)) if b.has("rk") else 0

## Its name inside a sentence.
static func what(b: Dictionary) -> String:
	return String(NAMES[kind_of(b)]).to_lower()

## " with the rocket on it": what is lost with this pad, "" = nothing. A ship that landed here with its own fuel is not (Flights.PAD_LOST).
static func on_it(b: Dictionary) -> String:
	return " with the %s on it" % what(b) if b.has("rk") and not b.rk.has("own") else ""

static func steps_of(b: Dictionary) -> Array:
	return KINDS[kind_of(b)]

static func _rk(step: int, kind: int) -> Dictionary:
	var rk := {"s": step, "n": 0}
	if kind != 0:
		rk["k"] = kind                    # a transport's row stays as it always was: old saves and hashes with it
	return rk

## 0 no rocket, 1 being built, 2 built and being filled, 3 ready.
static func state(b: Dictionary) -> int:
	if not b.has("rk"):
		return EMPTY
	var s := int(b.rk.s)
	return BUILDING if s < FUEL_STEP else FILLING if s == FUEL_STEP else READY

## "" or the plain reason this pad's rocket does not go on (or, with no rocket, why one cannot be ordered).
static func why(sim, b: Dictionary) -> String:
	var c = colony_of(sim, b)
	return "That launch pad is gone." if c == null else why_in(c, b)

## The rocket leaves the pad. "" = gone, else the reason.
static func take(sim, b: Dictionary) -> String:
	var e := ready(sim, b)
	if e == "":
		b.erase("rk")
	return e

## May the rocket on this pad take a crew and go? "" = yes, else the reason.
static func ready(sim, b: Dictionary) -> String:
	var e := _pad_error(sim, b)
	if e != "":
		return e
	match state(b):
		EMPTY:
			return "There is no rocket on this pad."
		BUILDING:
			return "The %s is not built yet." % what(b)
		FILLING:
			return "The %s is not full of fuel yet." % what(b)
	return ""

## May a rocket come down on this pad? "" = yes, else the reason.
static func can_put(sim, b: Dictionary) -> String:
	var e := _pad_error(sim, b)
	if e != "":
		return e
	return "There is already a %s on this pad." % what(b) if b.has("rk") else ""

## A rocket (or another ship: `kind`) comes down on this pad with an empty tank. "" = done, else the reason.
static func put(sim, b: Dictionary, kind := 0) -> String:
	var e := can_put(sim, b)
	if e == "":
		b["rk"] = _rk(FUEL_STEP, kind)
	return e

## Ids of this player's finished launch pads, in the order they were built.
static func of(sim, pid: int) -> Array:
	var out: Array = []
	var p = sim.player(pid)
	if p != null and p.colony != null:
		for b in p.colony.buildings:
			if b.kind == KIND and b.done:
				out.append(int(b.id))
	return out

# --- The order (command space_rocket) ------------------------------------------------------------------------------------

## The order as it came in. A changed client can send a list or a text here: anything but a whole number and a yes or no
## is refused before it is read. `kind` (Ships.Kind) says what to build: left out, a transport.
static func command(c, id, on, kind = 0) -> String:
	if typeof(kind) == TYPE_FLOAT and kind == int(kind):
		kind = int(kind)
	if typeof(kind) != TYPE_INT or kind < 0 or kind >= KINDS.size():
		return E_BAD
	if typeof(id) == TYPE_FLOAT and id == int(id):   # off the wire: JSON hands whole numbers over like this
		id = int(id)
	if typeof(id) != TYPE_INT or typeof(on) != TYPE_BOOL:
		return E_BAD
	return order(c, id, on, kind)

## Order a rocket (`kind`: or another ship) on pad `id` of colony c, or stop the one being built. "" = done, else the reason.
static func order(c, id: int, on: bool, kind := 0) -> String:
	var b = c.building(id)
	if b == null:
		return "That launch pad is gone."
	if b.kind != KIND:
		return "That is not a launch pad."
	if not on:
		return _stop(c, b)
	var e := order_error(c, b)
	if e == "":
		b["rk"] = _rk(0, kind)
	return e

## Why a rocket cannot be ordered here ("" = it can).
static func order_error(c, b: Dictionary) -> String:
	if not b.done:
		return "The launch pad is not finished yet."
	if b.has("rk"):
		return "There is already a %s on this pad." % what(b)
	if not c.tech.unlocked(TECH):
		return "Research %s first." % c.tech.name_of(TECH)
	return ""

static func _stop(c, b: Dictionary) -> String:
	match state(b):
		EMPTY:
			return "There is no rocket on this pad."
		FILLING, READY:
			return "The %s is already built." % what(b)
	var nm: String = NAMES[kind_of(b)]
	var left := _hand_back(c, b, 0)
	c._event("%s stopped. Unused goods went back to storage%s." % [nm, "" if left == 0
		else ", %d wait on the pad (storage full)" % left])
	return ""

## A ship that landed here leaves on its own fuel: what the crew has pumped so far goes back to storage.
static func leave(c, b: Dictionary) -> void:
	var left := _hand_back(c, b, fuel_in(b))
	if left > 0:
		c._event("Storage is full. Goods wait on the launch pad: %d." % left)

## The pad is empty again and its crew lets go of it; its goods and `tank` fuel go to storage. -> how many had no room
static func _hand_back(c, b: Dictionary, tank: int) -> int:
	c._release_all_for(int(b.id))                  # bundles in hand go back to b.inp, carried goods to storage
	b.erase("rk")
	b.inp[R.FUEL] += tank
	var left := 0
	for r in Defs.RES_COUNT:
		var n := int(b.inp[r])
		if n > 0:
			b.inp[r] = n - int(c.deposit(r, n))   # storage full: the rest waits on the pad for the next rocket
			left += int(b.inp[r])
	return left

# --- The crew (colony.gd _think_worker, industry.gd craft tasks) ------------------------------------------------------------

## A pad worker's next job: work a bundle that is ready, else fetch what the step still needs. Sets a task or a wait.
static func think(c, a: Dictionary, b: Dictionary) -> void:
	var st := state(b)
	if st == EMPTY or st == READY or int(b.get("pw", 0)) <= 0:
		a.wait = 60
		return
	var step: Dictionary = steps_of(b)[int(b.rk.s)]
	var q := _claimed(c, b)
	var free: int = int(step.n) - int(b.rk.n) - q.x - q.y   # bundles nobody has yet
	if free <= 0:
		a.wait = 60
		return
	var ok := true
	for e in step["in"]:
		ok = ok and int(b.inp[e[0]]) >= int(e[1]) * (q.x + 1)
	if ok:
		a.task = {"k": "craft", "s": "go", "b": b.id}
		return
	for e in step["in"]:
		if _fetch(c, a, b, int(e[0]), int(e[1]) * (free + q.x)):
			return
	a.wait = 60

## Workers with a bundle of this pad: (on their way to it, working on it).
static func _claimed(c, b: Dictionary) -> Vector2i:
	var q := Vector2i.ZERO
	for o in c.agents:
		var t: Dictionary = o.task
		if t.get("k", "") == "craft" and int(t.b) == int(b.id):
			if t.get("w", false):
				q.y += 1
			else:
				q.x += 1
	return q

## Colony._haul_in for the pad, but never more than `need` in all, so a finished step leaves nothing over.
static func _fetch(c, a: Dictionary, b: Dictionary, r: int, need: int) -> bool:
	var have := int(b.inp[r]) + int(b.inp_inc[r])
	var n := mini(Defs.CARRY_MAX, mini(mini(need, IN_CAP) - have, _avail(c, b, r)))
	if n <= 0:
		return false
	c.stock_reserved[r] += n
	b.inp_inc[r] += n
	a.task = {"k": "haul", "s": "src", "from": 0, "to": b.id, "r": r, "n": n}
	return true

static func _avail(c, b: Dictionary, r: int) -> int:
	var n: int = int(c.stock[r]) - int(c.stock_reserved[r])
	return n if c.cit_host == null else mini(n, c.cit_host.avail_for(b, r))

## At the pad: take one bundle out of the buffer and start on it.
static func arrive(c, a: Dictionary, b: Dictionary) -> void:
	var st := state(b)
	if st == EMPTY or st == READY:
		c._end(a)
		return
	var step: Dictionary = steps_of(b)[int(b.rk.s)]
	if int(b.rk.n) + _claimed(c, b).y >= int(step.n):
		c._end(a)
		return
	for e in step["in"]:
		if int(b.inp[e[0]]) < int(e[1]):
			c._end(a)
			return
	for e in step["in"]:
		b.inp[e[0]] -= int(e[1])
	a.task.w = true
	a.work = int(step.ticks) * 100

## One bundle is built in (or one load of fuel is in the tank).
static func finish(c, b: Dictionary) -> void:
	if state(b) == EMPTY or state(b) == READY:
		return
	b.rk.n = int(b.rk.n) + 1
	if int(b.rk.n) < int(steps_of(b)[int(b.rk.s)].n):
		return
	b.rk.s = int(b.rk.s) + 1
	b.rk.n = 0
	if int(b.rk.s) == FUEL_STEP:
		c._event("The %s is built. The crew is filling it with fuel." % NAMES[kind_of(b)].to_lower())
	elif int(b.rk.s) == STEPS.size() and not b.rk.has("q"):   # q: a ship on a route (flights.gd)
		c._event("The %s is ready on the launch pad. Right-click the pad, then press %s." % [NAMES[kind_of(b)].to_lower(), PRESS[kind_of(b)]])

## A crew member dropped its bundle: the goods go back into the pad's buffer.
static func release(b: Dictionary) -> void:
	if state(b) == EMPTY or state(b) == READY:
		return
	for e in steps_of(b)[int(b.rk.s)]["in"]:
		b.inp[e[0]] += int(e[1])

# --- Taking the pad down, losing it ------------------------------------------------------------------------------------------

## The pad is taken down with a rocket on it: the fuel in its tank joins the goods that come back (`back`).
static func add_salvage(c, b: Dictionary, back: Array) -> void:
	if not b.has("rk"):
		return
	back[R.FUEL] += fuel_in(b)
	if not b.rk.has("own"):
		c._event("The %s on the launch pad was scrapped with it. The goods built into it are gone." % NAMES[kind_of(b)].to_lower())

## Fuel in the rocket's tank.
static func fuel_in(b: Dictionary) -> int:
	var st := state(b)
	if st < FILLING:
		return 0
	var step: Dictionary = steps_of(b)[FUEL_STEP]
	return int(step["in"][0][1]) * (int(step.n) if st == READY else int(b.rk.n))

# --- For the panel, the picture and the public works ------------------------------------------------------------------------

## Bundles done of all bundles, in percent: the building steps (fuel left out).
static func built_pct(b: Dictionary) -> int:
	if not b.has("rk"):
		return 0
	var all := 0
	var got := 0
	for i in FUEL_STEP:
		var n := int(steps_of(b)[i].n)
		all += n
		got += n if i < int(b.rk.s) else int(b.rk.n) if i == int(b.rk.s) else 0
	return got * 100 / all

static func fuel_pct(b: Dictionary) -> int:
	var step: Dictionary = steps_of(b)[FUEL_STEP]
	return fuel_in(b) * 100 / (int(step["in"][0][1]) * int(step.n))

## Goods the rocket still has to be given: [[res, n], ...] in resource order. A bundle in a worker's hands counts as
## still to do. With no rocket: everything a new one of `kind` takes. Goods waiting on the pad are not taken off.
static func to_go(b: Dictionary, kind := 0) -> Array:
	var steps: Array = steps_of(b) if b.has("rk") else KINDS[kind]
	var need := Defs.zeros()
	var s := int(b.rk.s) if b.has("rk") else 0
	for i in range(s, steps.size()):
		var left: int = int(steps[i].n) - (int(b.rk.n) if i == s and b.has("rk") else 0)
		for e in steps[i]["in"]:
			need[e[0]] += int(e[1]) * left
	var out: Array = []
	for r in Defs.RES_COUNT:
		if int(need[r]) > 0:
			out.append([r, int(need[r])])
	return out

## The good this step waits for with nothing left to work on, or -1.
static func missing(c, b: Dictionary) -> int:
	var st := state(b)
	if st == EMPTY or st == READY:
		return -1
	var q := _claimed(c, b)
	if q.x + q.y > 0:
		return -1
	for e in steps_of(b)[int(b.rk.s)]["in"]:
		var r := int(e[0])
		if int(b.inp[r]) < int(e[1]) and int(b.inp_inc[r]) == 0 and _avail(c, b, r) <= 0:
			return r
	return -1

## The goods built into a whole rocket (or another ship: `kind`), without the fuel: [[res, n], ...] in resource order.
static func parts(kind := 0) -> Array:
	var got := Defs.zeros()
	for i in FUEL_STEP:
		for e in KINDS[kind][i]["in"]:
			got[e[0]] += int(e[1]) * int(KINDS[kind][i].n)
	var out: Array = []
	for r in Defs.RES_COUNT:
		if int(got[r]) > 0:
			out.append([r, int(got[r])])
	return out

## True while the crew has something to do here (staffing asks).
static func busy(b: Dictionary) -> bool:
	var st := state(b)
	return st == BUILDING or st == FILLING

static func why_in(c, b: Dictionary) -> String:
	if not b.done:
		return "The launch pad is not finished yet."
	match state(b):
		EMPTY:
			return order_error(c, b)
		READY:
			return ""
	if int(b.workers) <= 0:
		return "Nobody works here. Add workers."
	if int(b.get("pw", 0)) <= 0:
		return "No power. Connect it to a power plant."
	var r := missing(c, b)
	return "" if r < 0 else "Out of %s. Get more into storage." % Defs.RES_NAMES[r]

## The colony whose building this row is, or null.
static func colony_of(sim, b: Dictionary):
	for p in sim.players:
		if p.colony != null and is_same(p.colony.building(int(b.get("id", 0))), b):
			return p.colony
	return null

static func _pad_error(sim, b: Dictionary) -> String:
	if colony_of(sim, b) == null:
		return "That launch pad is gone."
	if b.kind != KIND:
		return "That is not a launch pad."
	return "" if b.done else "The launch pad is not finished yet."
