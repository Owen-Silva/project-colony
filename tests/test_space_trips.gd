extends RefCounted
## Lane space-wire, the proof: a thousand random trips of three players through the orders they really give, with
## friends who leave and join, saves, ships that get lost and a planet that falls asleep in between. Everybody and
## everything is counted before and after every step of a trip (the clock stands still while something is counted).
## Nobody and nothing may be lost or doubled, and the digest must be the same on Linux and on Windows.

const Defs = preload("res://sim/defs.gd")
const Commands = preload("res://sim/commands.gd")
const Ships = preload("res://sim/space/ship.gd")
const Rest = preload("res://sim/space/rest.gd")
const Universe = preload("res://sim/space/universe.gd")
const Flights = preload("res://sim/space/flights.gd")
const Manifest = preload("res://sim/space/manifest.gd")
const Census = preload("res://sim/space/census.gd")
const Pad = preload("res://sim/space/pad.gd")
const PadTest = preload("res://tests/test_space_pad.gd")
const ShipTest = preload("res://tests/test_space_ship.gd")
const F = preload("res://tests/test_space_flights.gd")
const RestTest = preload("res://tests/test_space_rest.gd")

const PLAYERS := 3
const TRIPS := 1000
const ROUNDS := 30000
const SILLY := 8                       # one turn in so many gives an order without looking first: most of those are refused
const STAYS := 40                      # rounds a friend's machine is compared before it goes on alone
const CLOSE := 12                      # and so many of them after every single step, so a fault names the one that made it

var t
var ms: Array = []                     # the machines: the host, and a friend who has joined
var rng := RandomNumberGenerator.new()
var n := {}
var bad := 0
var dig := 1
var friend := 0                        # rounds since he joined
var crowd := []                        # [planet, player, who lived there] while a town is over the cap for a test
var known := {}                        # {count, hash} of ms[0], empty after anything but _act
var whys := {}                         # {order: {why it was refused: how often}}
var asleep_sum := {}                   # {hash of the text: its count}
var spots: Array = []                  # places on the other planet for a first landing
var lately: Array = []                 # what happened since the machines were last found equal

# --- Counting --------------------------------------------------------------------------------------------------------

func _did(what: String, k := 1) -> void:
	n[what] = int(n.get(what, 0)) + k

func _wrong(why: String) -> void:
	bad += 1
	t.check(false, "trip %d, tick %d: %s" % [int(n.get("trips", 0)), ms[0].tick, why])
	if bad == 1:                        # the first one, in full: the test stops here
		var u = ms[0]
		print("SPACEWIRE FAULT players at %s, online %s; awake %s, asleep %s" % [range(u.home.players.size()).map(u.where),
			range(u.home.players.size()).map(u.online), u.ids, Rest.nap_ids(u)])
		for r: Dictionary in u.fleet.rows:
			print("SPACEWIRE FAULT ship %s" % JSON.stringify(r).left(300))

## Everybody and everything: the planets awake, the one asleep, and aboard. Heroes are looked at by _heroes: one whose
## player is offline stands nowhere.
func _count(u) -> Dictionary:
	var d := {}
	for id: int in u.ids:
		d = Census.add(d, Census.of_sim(u.bodies[id]))
	for id: int in Rest.nap_ids(u):
		var h: int = int(u.naps[id].hash)
		if not asleep_sum.has(h):
			asleep_sum = {h: Census.of_sim(Rest.copy(u, id))}
		d = Census.add(d, asleep_sum[h])
	for r: Dictionary in u.fleet.rows:
		d = Census.add(d, Census.of_load(r.load))
	d.erase("heroes")
	d.erase("hero hp")
	return d

## Every hero is in exactly one place, the one the game says.
func _heroes(what: String) -> void:
	var u = ms[0]
	for pid in PLAYERS:
		var at: int = u.where(pid)
		var stands: Array = F._here(u, pid)
		var aboard: Array = []
		for r: Dictionary in u.fleet.rows:
			if (r.load as Dictionary).has("hero") and int(r.pid) == pid:
				aboard.append(-int(r.id))
		var ok: bool = stands == [] and aboard == [at] if at < 0 else aboard == [] and stands == ([at] if u.online(pid) else [])
		if not ok:
			_wrong("%s: hero %d is at %d, stands on %s, aboard %s" % [what, pid, at, stands, aboard])

func _same(what: String) -> void:
	for k in range(1, ms.size()):
		if F._hash(ms[k]) != F._hash(ms[0]):
			_wrong("%s: the friend's machine has another world: %s" % [what, _changed(_parts(ms[0]), _parts(ms[k]))])
			print("SPACEWIRE FAULT since they were equal: %s" % ", ".join(lately))
			for l: String in _apart(ms[0], ms[k]):
				print("SPACEWIRE FAULT host | friend  %s" % l)
			ms.resize(1)
			return
	lately = []

## After one step on every machine: the friend's is looked at each time while he is new.
func _step_done(what: String) -> void:
	if ms.size() < 2:
		return
	lately.append(what)
	if friend < CLOSE:
		_same(what)

## Where two worlds differ, by the names in their saves, then by the place in the hashed state (what no save has).
static func _apart(a, b) -> Array:
	var out: Array = []
	_differ(JSON.parse_string(JSON.stringify(a.to_dict())), JSON.parse_string(JSON.stringify(b.to_dict())), "save", out, 24)
	var by_hash: Array = []
	_differ(a.canonical(), b.canonical(), "space", by_hash, 8)
	for id: int in a.ids:
		if b.bodies.has(id):
			_differ(a.bodies[id].state_array(), b.bodies[id].state_array(), "planet %d" % id, by_hash, 24)
	return out + by_hash

static func _differ(a, b, at: String, out: Array, most: int) -> void:
	if out.size() >= most or typeof(a) == typeof(b) and a == b:
		return
	if a is Array and b is Array:
		if a.size() != b.size():
			out.append("%s: %d | %d entries" % [at, a.size(), b.size()])
		for i in mini(a.size(), b.size()):
			_differ(a[i], b[i], "%s/%d" % [at, i], out, most)
	elif a is Dictionary and b is Dictionary:
		for k in a:
			_differ(a[k], b.get(k), "%s/%s" % [at, k], out, most)
		for k in b:
			if not a.has(k):
				_differ(null, b[k], "%s/%s" % [at, k], out, most)
	else:
		out.append("%s: %s | %s" % [at, str(a).left(120), str(b).left(120)])

func _known() -> Dictionary:
	if known.is_empty():
		known = {"count": _count(ms[0]), "hash": _parts(ms[0])}
	return known

## The hash by parts: who is away, the ships, orders that wait for their turn, who sleeps, then every planet awake.
static func _parts(u) -> Dictionary:
	var c: Array = u.canonical()
	var out := {"who is away": hash(c[0]), "the ships": hash(c[1]), "orders that wait": hash(c[2]), "who sleeps": hash(c[3])}
	for id: int in u.ids:
		out["planet %d" % id] = u.bodies[id].state_hash()
	return out

static func _changed(a: Dictionary, b: Dictionary) -> String:
	var all: Array = a.keys() + b.keys().filter(func(k): return not a.has(k))
	return ", ".join(all.filter(func(k): return a.get(k) != b.get(k)))

## One thing happens on every machine with the clock standing still. `gone` = what is meant to be lost with it.
## -> true when it changed anything.
func _act(op: String, what: Callable, gone := {}) -> bool:
	var u = ms[0]
	var was := _known()
	var rows := JSON.stringify(u.fleet.to_dict())
	var tanks := _tanks(u)
	var slept := {}
	for id: int in Rest.nap_ids(u):
		slept[id] = u.tick - int(u.naps[id].since)
	for id: int in u.ids:               # (lines for the screen, no part of the world)
		u.bodies[id].events.clear()
		u.bodies[id].event_to.clear()
	for m in ms:
		what.call(m)
	known = {}
	var now := _known()
	var before: Dictionary = was.count
	var after := Census.add(now.count, gone)
	for id: int in u.ids:               # a ship that came down off a pad at home is taken apart: its parts are goods again
		for line: String in u.bodies[id].events:
			if line.begins_with(Flights.APART.get_slice("%", 0)):
				before = Census.add(before, Census.of_load({"goods": Pad.parts()}))
				_did("taken apart")
	for id: int in tanks:               # it left on its own fuel: what its crew had pumped in for it goes back to storage
		var gone_up: Dictionary = u.fleet.ship(id)
		if not gone_up.is_empty() and int(gone_up.ph) != Ships.Ph.LOADING:
			before = Census.add(before, Census.of_load({"goods": [[Defs.Res.FUEL, tanks[id]]]}))
			_did("tank given back")
	var woke: Array = slept.keys().filter(u.awake)
	for id: int in woke:                # his hero stands on it, or a ship is there: what its towns did asleep is booked with it
		before = Census.add(before, _news_of(id, slept[id]))
		_did("wakes in a step")
	if not woke.is_empty():
		before = _things(before)
		after = _things(after)
	var d := Census.diff(before, after)
	if not d.is_empty():
		_wrong("%s: %s" % [op, str(d.slice(0, 8))])
	_heroes(op)
	var moved: bool = JSON.stringify(u.fleet.to_dict()) != rows
	if was.hash != now.hash and not moved and op in ["load", "unload", "launch", "sent on", "land", "name"]:
		_wrong("%s was refused and still changed the world: %s" % [op, _changed(was.hash, now.hash)])
	if moved:
		for id: int in u.ids:
			var b := Census.books(u.bodies[id])
			if b != "":
				_wrong("%s: books of planet %d: %s" % [op, id, b])
	_did(op if was.hash != now.hash else op + " refused")
	dig = ShipTest._mix(ShipTest._mix(dig, op.hash()), int(now.count.get("people", 0)) * 1000 + u.fleet.rows.size())
	_step_done(op)
	return was.hash != now.hash

## Ship id -> fuel in the tank of its pad, for ships that stand on a pad with fuel of their own (no census counts a tank).
static func _tanks(u) -> Dictionary:
	var out := {}
	for r: Dictionary in u.fleet.rows:
		var body := int(r.from)
		if int(r.ph) != Ships.Ph.LOADING or int(r.get("pad", 0)) <= 0 or int(r.get("fuel", 0)) <= 0 or not u.bodies.has(body):
			continue
		var p = u.bodies[body].player(int(r.pid))
		var b = p.colony.building(int(r.pad)) if p != null and p.colony != null else null
		if b != null and not b.is_empty() and Pad.fuel_in(b) > 0:
			out[int(r.id)] = Pad.fuel_in(b)
	return out

## An order as a player gives it. For a planet asleep it waits there, and the planet wakes for it.
func _order(op: String, cmd: Dictionary, pid: int, body: int) -> bool:
	if not ms[0].asleep(body):
		_ask_first(op, cmd, pid, body)
		return _act(op, func(m): F._do(m, cmd.duplicate(true), pid, body))
	_act("order that waits", func(m): F._do(m, cmd.duplicate(true), pid, body))
	if (ms[0].naps[body].held as Array).is_empty():
		return false
	_wake(body)
	if ms[0].asleep(body):
		return false
	# The planet handed the order over: a ship's order is on the game's list now, a town's on the planet's own. It leaves
	# that list with its turn, refused or not. So the world before it is compared as if both were empty, or every refusal
	# would look like a change.
	var s = ms[0].bodies[body]
	var waits := [ms[0]._orders.size(), s.pending_count()]
	if waits != ([1, 0] if String(cmd.type) in ms[0].SHIP_ORDERS else [0, 1]):
		_wrong("%s: after the planet woke for one order %d wait for ships and %d for its towns" % ([op] + waits))
	_known().hash["orders that wait"] = hash(Rest.texts([]))
	_known().hash["planet %d" % body] = _idle_hash(s)
	_ask_first(op, cmd, pid, body)
	var had := _auto(ms[0], pid, body)
	var done := _act(op, func(m): m.apply_due())
	if String(cmd.type) == "auto_assign":
		_obeyed(cmd, pid, body, had)
	return done

## The planet's hash as if no order waited there.
static func _idle_hash(s) -> int:
	var q: Array = s._queue
	s._queue = []
	var h: int = s.state_hash()
	s._queue = q
	return h

static func _auto(u, pid: int, body: int) -> bool:
	var p = u.bodies[body].player(pid)
	return p != null and p.colony != null and p.colony.auto_assign

## A town order that waited has had its turn: the town has the setting it asked for, on every machine, and nothing waits.
func _obeyed(cmd: Dictionary, pid: int, body: int, had: bool) -> void:
	var may: bool = not cmd.on or ms[0].bodies[body].player(pid).colony.tech.rule_unlocked("logistics")
	var want: bool = cmd.on if may else had
	for m in ms:
		if _auto(m, pid, body) != want or m.bodies[body].pending_count() != 0:
			_wrong("the town order of player %d (%s) was lost: it is %s, %d still wait" % [pid, cmd.on, _auto(m, pid, body), m.bodies[body].pending_count()])
	if want != had:
		_did("town obeyed")

## Why a load or a launch will be refused, counted. The question is put to one machine only: if it wrote anything, _same would tell.
func _ask_first(op: String, cmd: Dictionary, pid: int, body: int) -> void:
	if not op in ["load", "launch", "sent on"]:
		return
	var u = ms[0]
	var pad := int(cmd.pad)
	var why := _load_error(u, pid, body, pad, cmd.want) if op == "load" else Flights.launch_error(u, pid, body, pad, int(cmd.to))
	if op != "load" and why == "" and (int(cmd.x) != -1 or int(cmd.y) != -1):
		var r := Flights.waiting(u, pid, pad)
		if r.is_empty():
			r = Flights.standing(u, pid, body, pad)
		why = Flights.place_error(u, pid, int(cmd.to), r.load, int(cmd.x), int(cmd.y))
	if why != "":
		if not whys.has(op):
			whys[op] = {}
		whys[op][why] = int(whys[op].get(why, 0)) + 1

## Why nobody and nothing of `want` gets aboard, "" = it does.
static func _load_error(u, pid: int, body: int, pad: int, want: Dictionary) -> String:
	var why := Flights.pad_error(u, pid, body, pad)
	if why != "":
		return why
	var s = u.bodies[body]
	var c = s.player(pid).colony if s.player(pid) != null else null
	var l: Dictionary = Flights.standing(u, pid, body, pad).get("load", {})
	var ids := Manifest._ids(want.get("people", []))
	var sqs := Manifest._ids(want.get("squads", []))
	var goods := Manifest._goods(want.get("goods", []))
	if want.get("hero") == true and (l.has("hero") or u.where(pid) != body):
		return Manifest.E_HERO
	if ids.is_empty() and sqs.is_empty() and goods.is_empty():
		return "" if want.get("hero") == true else Manifest.E_NOTHING
	if c == null:
		return Manifest.E_NO_TOWN
	why = Manifest._people_error(c, ids, l)
	if why == "":
		why = Manifest._squads_error(s, c, pid, sqs, l)
	return why if why != "" else Manifest._goods_error(c, goods, l)

## The planet wakes: it has what it had, and what its towns did meanwhile as the news tell it.
func _wake(id: int) -> void:
	var u = ms[0]
	var was: Dictionary = _known().count
	var slept: int = u.tick - int(u.naps[id].since)
	for m in ms:
		Rest.wake(m, id)
	known = {}
	if u.asleep(id):
		_wrong("it does not wake")
		return
	var d := Census.diff(_things(Census.add(was, _news_of(id, slept))), _things(_known().count))
	if not d.is_empty():
		_wrong("woken after %d ticks: %s" % [slept, str(d.slice(0, 8))])
	_heroes("wake")
	_did("wakes")
	_step_done("wake")

## What the towns of planet `id`, awake since this tick, did in their sleep as the news tell it: goods and people, more or less.
func _news_of(id: int, slept: int) -> Dictionary:
	var u = ms[0]
	var more := {}
	for pid in PLAYERS:
		var e: Dictionary = (u.told.get(pid, {}) as Dictionary).get(id, {})
		if slept > 0 and not e.is_empty() and int(e.tick) == u.tick:
			for g: Array in e.goods:
				Census._good(more, int(g[0]), int(g[1]))
				_did("goods in the news")
			Census._n(more, "people", int(e.came) + int(e.born))
			_did("people in the news", int(e.came) + int(e.born))
	return more

static func _things(d: Dictionary) -> Dictionary:
	var out := {}
	for k: String in d:
		if k in ["people", "units", "squads", "coins"] or k.begins_with("good ") or k.begins_with("arms ") or k.begins_with("unit kind") \
				or k.begins_with("supply "):
			out[k] = d[k]
	return out

# --- What happens between two trips -------------------------------------------------------------------------------------

## Every colony gets the clock it has between two turns on a machine that plays: one behind its planet's. One that has just
## been loaded holds 0 until its first turn, and what an edit makes there would be dated from the planet's first day.
func _clocks() -> void:
	for m in ms:
		for id: int in m.ids:
			if m.awake(id):
				for p in m.bodies[id].players:
					if p.colony != null:
						p.colony.tick = maxi(0, int(m.bodies[id].tick) - 1)

## The test puts something into the world, on every machine alike.
func _edit(what: Callable) -> void:
	_clocks()
	for m in ms:
		what.call(m)
		Rest.gather(m)                  # (not in a tick and not an order, so the diaries have to hear of it here)
	known = {}
	_step_done("edit in line %d" % int(get_stack()[1].line) if get_stack().size() > 1 else "edit")

func _steps(k: int) -> void:
	if k <= 0:
		return
	var u = ms[0]
	var was := {}
	for r: Dictionary in u.fleet.rows:
		was[int(r.id)] = JSON.stringify(r.load)
	var slept: bool = u.asleep(u.target())
	for m in ms:
		for i in k:
			m.step()
	known = {}
	if u.asleep(u.target()) != slept:
		_did("woke by itself" if slept else "fell asleep by itself")
	for r: Dictionary in u.fleet.rows:
		if was.has(int(r.id)) and int(r.ph) == Ships.Ph.WAY and JSON.stringify(r.load) != was[int(r.id)]:
			_wrong("the load of ship %d changed on the way" % int(r.id))
	_heroes("%d ticks" % k)
	_step_done("%d ticks" % k)

static func _free(s, c, w: int, h: int) -> Vector2i:
	for r in range(5, 40):
		for dy in range(-r, r + 1):
			for dx in range(-r, r + 1):
				if maxi(absi(dx), absi(dy)) != r:
					continue
				var ok := true
				for oy in range(-1, h + 1):
					for ox in range(-1, w + 1):
						ok = ok and s.world.passable(posmod(c.home.x + dx + ox, Defs.WORLD_W), c.home.y + dy + oy)
				if ok:
					return Vector2i(posmod(c.home.x + dx, Defs.WORLD_W), c.home.y + dy)
	return Vector2i(-1, -1)

static func _build(s, pid: int, kind: String) -> void:
	var c = s.player(pid).colony
	var at := _free(s, c, Defs.bdef(kind).size.x, Defs.bdef(kind).size.y)
	if at.x < 0:
		return
	var b: Dictionary = c._new_building(kind, at.x, at.y)
	c._add_building(b)
	c.debug_complete(int(b.id))

static func _fill(u, body: int, pid: int) -> void:
	for id: int in Pad.of(u.bodies[body], pid):
		u.bodies[body].player(pid).colony.building(id)["rk"] = {"s": Pad.STEPS.size(), "n": 0}

## The towns get what they need to go on: people, bread and goods, soldiers, full rockets, something in the bag.
func _supply() -> void:
	var u = ms[0]
	for id: int in u.ids:
		for pid in PLAYERS:
			var p = u.bodies[id].player(pid)
			if p == null or p.colony == null:
				continue
			var c = p.colony
			var few: int = 18 if id == u.HOME else 3
			if c.agents.size() < few:
				_edit(func(m): ShipTest._grow(m.bodies[id], pid, 4))
			if rng.randi_range(0, 9) == 0:
				var r: int = [Defs.Res.BREAD, 0, 3, 6][rng.randi_range(0, 3)]
				if int(c.stock[r]) < 120:
					_edit(func(m): m.bodies[id].player(pid).colony.deposit_goods(r, 50))
			if (c.mil == null or c.mil.sol.size() < 10) and rng.randi_range(0, 14) == 0:
				var cls: int = [0, 1, 3, 4][rng.randi_range(0, 3)]
				var men := rng.randi_range(1, 4)
				var left: int = [-1, 900][rng.randi_range(0, 1)]
				var kit: Array = [] if rng.randi_range(0, 1) == 0 else [rng.randi_range(0, 5), rng.randi_range(0, 2)]
				_edit(func(m): ShipTest._squad(m.bodies[id], pid, cls, men, left, kit))
			if rng.randi_range(0, 19) == 0:      # somebody buys what the ships taken apart left, or storage stays full for good
				_edit(func(m):
					for g: Array in Pad.parts():
						m.bodies[id].player(pid).colony.withdraw(int(g[0]), 100000))
				_edit(func(m): _sell(m.bodies[id].player(pid).colony))      # and what else lies there: parts find no room beside it
			if rng.randi_range(0, 3) == 0 and (id == u.HOME or rng.randi_range(0, 5) == 0):
				if Pad.of(u.bodies[id], pid).is_empty():
					_edit(func(m): _build(m.bodies[id], pid, "warehouse"))
					_edit(func(m): _build(m.bodies[id], pid, Pad.KIND))
				_edit(func(m): _fill(m, id, pid))
			if id != u.HOME and not c.tech.rule_unlocked("logistics") and rng.randi_range(0, 2) == 0:
				_edit(func(m): m.bodies[id].player(pid).colony.tech.unlock("logistics"))      # the town order of _nights needs it
			if p.present and rng.randi_range(0, 19) == 0:
				var good: String = Defs.RES_IDS[rng.randi_range(0, 6)]
				var many := rng.randi_range(1, 9)
				_edit(func(m):
					var s = m.bodies[id]
					s._flush_hero()
					s.player(pid).hero.pack[good] = many
					ShipTest._sync_pack(s, s.player(pid)))

## He sells what is no food down to a small heap of each: nobody in these towns builds or trades, so it only piles up.
static func _sell(c) -> void:
	for r in Defs.RES_COUNT:
		if not c.is_food(r) and int(c.stock[r]) > 20:
			c.withdraw(r, int(c.stock[r]) - 20)

## Somebody leaves or comes back. Who comes back has the host's save on a machine of his own.
func _come_and_go() -> void:
	var u = ms[0]
	var pid := rng.randi_range(0, PLAYERS - 1)
	if u.online(pid):
		if rng.randi_range(0, 24) == 0:
			_act("leaves", func(m): _tell(m, Commands.player_offline(0, pid)))
			if u.where(pid) < 0:
				_did("leaves in the ship")
	elif rng.randi_range(0, 5) == 0:
		if ms.size() == 1:
			var got: Array = RestTest._reload(u)
			if got[0] != "":
				_wrong("the friend can't load the world: %s" % got[0])
			else:
				ms.append(got[1])
				friend = 0
				_same("joins")
				_did("machines joined")
		if u.where(pid) < 0:
			_did("joins in the ship")
		_act("joins", func(m): _tell(m, Commands.player_online(0, pid)))
	if ms.size() > 1:
		friend += 1
		_same("%d rounds together" % friend)
		if friend >= STAYS and ms.size() > 1:
			ms = [ms[1]]                # the host leaves for good: the world goes on from what the friend has
			known = {}
			_did("hosts changed")

static func _tell(u, cmd: Dictionary) -> void:
	u.enqueue_net(cmd)
	u.apply_due()

var hands := {}               # player -> the setting his town on the other planet had when it was last awake

## The other planet falls asleep as soon as nobody needs it, sleeps for days, and wakes for an order.
func _nights(to: int) -> void:
	var u = ms[0]
	if u.awake(to):
		for q in PLAYERS:
			hands[q] = _auto(u, q, to)
		if int(Rest._row(u, to).stay) > u.tick and rng.randi_range(0, 1) == 0:
			_edit(func(m): Rest._row(m, to).stay = m.tick)         # as if its minute were over
		if rng.randi_range(0, 1) == 0 and Rest.why_awake(u, to) == "":
			_act("sleeps", func(m): Rest.put_to_sleep(m, to))
	elif u.asleep(to):
		if rng.randi_range(0, 5) == 0:
			var more := rng.randi_range(0, 2 * Defs.DAY_TICKS)
			_edit(func(m): m.naps[to].since = maxi(0, int(m.naps[to].since) - more))
		var pid := rng.randi_range(0, PLAYERS - 1)
		if rng.randi_range(0, 1) == 0 and u.online(pid):
			var on: bool = (not hands.get(pid, false)) if rng.randi_range(0, 4) > 0 else rng.randi_range(0, 1) == 0      # mostly the setting the town has not
			_order("town order", RestTest._order(to, on, pid), pid, to)

# --- The trips -----------------------------------------------------------------------------------------------------------

func _want(body: int, pid: int) -> Dictionary:
	var s = ms[0].bodies.get(body)
	if s == null:
		return {"goods": [[Defs.Res.BREAD, rng.randi_range(1, 20)]]}
	return ShipTest._want(s, pid, rng)

## What a player who looks first loads: only what the ship will take. {} = there is nothing for it here.
func _fit(body: int, pid: int, pad: int) -> Dictionary:
	var u = ms[0]
	var want := _want(body, pid)
	if not u.awake(body):
		return want                     # nobody can look: the order waits for the planet
	var out := {}
	for k: String in ["hero", "people", "squads"]:
		if want.has(k) and _load_error(u, pid, body, pad, {k: want[k]}) == "":
			out[k] = want[k]
	for g: Array in want.get("goods", []) + [[Defs.Res.BREAD, 5]]:
		if not out.has("goods") and int(g[1]) > 0 and _load_error(u, pid, body, pad, {"goods": [g]}) == "":
			out["goods"] = [g]
	return out

## A ship that can't fly again: its rocket is gone or its fuel is used, and storage has no room for the rest of its load.
static func _stuck(r: Dictionary) -> bool:
	return int(r.ph) == Ships.Ph.LOADING and int(r.get("pad", 0)) < 0 and int(r.get("fuel", 0)) == 0

## A place for ship r on planet `to`: mostly a good one. (-1, -1) = he picks none.
func _place(r: Dictionary, to: int) -> Vector2i:
	var u = ms[0]
	var k := rng.randi_range(0, 9)
	if k == 0:
		return Vector2i(rng.randi_range(-2, Defs.WORLD_W + 1), rng.randi_range(-2, Defs.WORLD_H + 1))
	if u.population(int(r.pid), to) < 0:
		return spots[rng.randi_range(0, spots.size() - 1)] if k < 8 else Vector2i(-1, -1)
	if k < 5 or not u.awake(to):
		return Vector2i(-1, -1)
	var h: Vector2i = u.bodies[to].player(int(r.pid)).colony.home
	for i in 8:
		var q := Vector2i(posmod(h.x + rng.randi_range(-30, 30), Defs.WORLD_W), h.y + rng.randi_range(-30, 30))
		if u.landing(to, q.x, q.y, int(r.id)) == "":
			return q
	return Vector2i(-1, -1)

## A town over the cap for a while: the hero gets out alone there, his people wait or are sent on.
func _crowd(body: int, pid: int) -> void:
	var p = ms[0].bodies[body].player(pid) if ms[0].awake(body) else null
	if p == null or p.colony == null or not crowd.is_empty() or p.colony.agents.size() > Defs.POP_MAX:
		return
	var more: int = Defs.POP_MAX + 1 - p.colony.agents.size()
	crowd = [body, pid, p.colony.agents.map(func(a): return int(a.id))]
	_edit(func(m): ShipTest._grow(m.bodies[body], pid, more))

func _room_again() -> void:
	if crowd.is_empty() or rng.randi_range(0, 11) > 0 or not ms[0].awake(crowd[0]):
		return
	var was: Array = crowd
	crowd = []
	_clocks()
	for m in ms:
		var c = m.bodies[was[0]].player(was[1]).colony
		for a in c.agents.duplicate():
			if not was[2].has(int(a.id)):
				c._kill(a, "a test")
	known = {}
	_step_done("room again")

func _arrive(r: Dictionary) -> void:
	var u = ms[0]
	var id := int(r.id)
	var to := int(r.to)
	if u.asleep(to):
		_wake(to)
	var c: Dictionary = r.load
	var had := {"people": (c.get("people", []) as Array).size(), "squads": (c.get("squads", []) as Array).size(),
		"soldiers": Manifest.soldiers_in(c), "goods": Manifest.goods_in(c), "heroes": 1 if c.has("hero") else 0}
	if had.people + had.squads > 0 and rng.randi_range(0, 2 if had.heroes == 1 else 11) == 0:
		_crowd(to, int(r.pid))
	_act("arrives", func(m): F._arrive(m, id))
	if had.heroes == 1 and u.where(int(r.pid)) == to and not u.fleet.ship(id).is_empty() and int(u.fleet.ship(id).ph) == Ships.Ph.WAY:
		_did("hero alone")
	if int(u.fleet.ship(id).get("ph", Ships.Ph.LOADING)) != Ships.Ph.WAY:
		_did("trips")
		for k: String in had:
			_did("landed " + k, had[k])
		if not u.online(int(r.pid)):
			_did("landed offline")

## One player's turn. He looks before he gives an order, as the ship menu makes him: he loads a rocket that is ready, leaves
## with what is aboard, and empties a ship without fuel. One turn in SILLY he does not look.
func _turn(pid: int, to: int) -> void:
	var u = ms[0]
	var rows: Array = u.fleet.rows.filter(func(r): return int(r.pid) == pid)
	var on: bool = u.online(pid)
	var silly := rng.randi_range(0, SILLY - 1) == 0
	var busy: int = rows.filter(func(r): return int(r.ph) == Ships.Ph.WAY or not (r.load as Dictionary).is_empty() and not _stuck(r)).size()
	if on and (rows.is_empty() or (busy < 3 and rows.size() < 9 and rng.randi_range(0, 2) == 0)) and _new_ship(pid, to, silly):
		return
	if rows.is_empty():
		return
	var r: Dictionary = rows[rng.randi_range(0, rows.size() - 1)]
	var id := int(r.id)
	var k := rng.randi_range(0, 99)
	if int(r.ph) == Ships.Ph.LOADING:
		if on:
			_on_ground(r, u.HOME if int(r.from) == to else to, silly)
	elif on and u.fleet.phase(r, u.tick) == Ships.Ph.WAITING and k < 60:
		var there: int = u.HOME if int(r.to) == to else to
		var at := _place(r, there)
		_order("sent on", Commands.space_launch(0, -id, there, at.x, at.y), pid, u.HOME)
	elif int(r.ph) == Ships.Ph.WAY:
		if k < 5:
			var gone := Census.of_load(r.load)
			gone.erase("heroes")
			gone.erase("hero hp")
			_act("lost", func(m): Flights.lose(m, id), gone)
		elif k < 10 and on:
			_order("name", Commands.space_name(0, id, ["Dawn", "Old Tom", "  ", "Kite 2"][rng.randi_range(0, 3)]), pid, u.HOME)
		elif k < 30 and on:
			var at := _place(r, int(r.to))
			_order("land", Commands.space_land(0, id, at.x, at.y), pid, u.HOME)
		else:
			_arrive(r)

## A rocket on one of his pads is loaded. -> false when he sees that none is ready, or nothing to send.
func _new_ship(pid: int, to: int, silly: bool) -> bool:
	var u = ms[0]
	var body: int = to if u.awake(to) and u.population(pid, to) >= 0 and rng.randi_range(0, 2) == 0 else u.HOME
	var pads := Pad.of(u.bodies[body], pid)
	if not silly:
		pads = pads.filter(func(b): return Flights.standing(u, pid, body, b).is_empty() and Flights.pad_error(u, pid, body, b) == "")
	if pads.is_empty():
		return false
	var want := _want(body, pid) if silly else _fit(body, pid, pads[0])
	if want.is_empty() and not silly:
		return false
	_order("load", Commands.space_load(0, pads[0], want), pid, body)
	return true

## The rocket under his ship `id` is lost. A ship can stand on a planet that sleeps: that one wakes first, as nothing burns there
## before it does. Afterwards the ship has no pad on any machine, or is gone if nothing was aboard.
func _rocket_gone(id: int, pid: int, body: int, pad: int) -> void:
	if ms[0].asleep(body):
		_wake(body)
		_did("wakes for a lost rocket")
	for m in ms:
		if not m.awake(body):
			_wrong("ship %d stands on planet %d, which is %s" % [id, body, "asleep" if m.asleep(body) else "not in the game"])
			return
	_act("rocket gone", func(m):
		m.bodies[body].player(pid).colony.building(pad).erase("rk")
		Flights.fly(m))
	for m in ms:
		var q: Dictionary = m.fleet.ship(id)
		if not q.is_empty() and int(q.pad) != -id:
			_wrong("the rocket of ship %d is gone and it still stands on pad %d" % [id, int(q.pad)])

## An order for his ship r that stands on a planet; `there` is the other one.
func _on_ground(r: Dictionary, there: int, silly: bool) -> void:
	var u = ms[0]
	var pid := int(r.pid)
	var body := int(r.from)
	var pad := int(r.pad)
	var empty: bool = (r.load as Dictionary).is_empty()
	var k := rng.randi_range(0, 99)
	var what := "launch"
	if k < 20:
		what = "load"
	elif k < 28:
		what = "unload"
	elif k < 32 and pad > 0:
		what = "rocket gone"
	if not silly:
		if _stuck(r):
			what = "unload"
		elif empty:
			what = "load"
		elif what == "launch" and u.awake(body) and Flights.launch_error(u, pid, body, pad, there) != "":
			what = "load" if k < 60 else "unload"      # nobody aboard who can found a town, or the town there is full
	match what:
		"load":
			var want := _want(body, pid) if silly else _fit(body, pid, pad)
			if silly or not want.is_empty():
				_order("load", Commands.space_load(0, pad, want), pid, body)
		"unload":
			_order("unload", Commands.space_unload(0, pad), pid, body)
		"rocket gone":
			_rocket_gone(int(r.id), pid, body, pad)
		"launch":
			var at := _place(r, there)
			_order("launch", Commands.space_launch(0, pad, there, at.x, at.y), pid, body)

## What fills player pid's storage at home: [slots, free, room for goods that are no food, food stored, the four biggest heaps],
## and what his ships that can't fly still hold.
func _store(pid: int) -> Array:
	var u = ms[0]
	var c = u.home.player(pid).colony
	var heaps: Array = range(Defs.RES_COUNT)
	heaps.sort_custom(func(x, y): return int(c.stock[x]) > int(c.stock[y]) or int(c.stock[x]) == int(c.stock[y]) and x < y)
	var held := 0
	for r: Dictionary in u.fleet.rows:
		if int(r.pid) == pid and _stuck(r):
			held += Manifest.goods_in(r.load)
	return [c.capacity(), c.storage_free(), c.room_for(Defs.Res.STEEL), c.food_stored(),
		heaps.slice(0, 4).map(func(r): return "%s %d" % [Defs.RES_IDS[r], int(c.stock[r])]), held]

func test_trips_a_thousand_with_three_players(p_t) -> void:
	t = p_t
	var ms0 := Time.get_ticks_msec()
	rng.seed = 20261222
	var u = Universe.around(PadTest._town(0))
	u.home.add_player("Sam", "Free Folk", 1)
	u.home.add_player("Kim", "", 2)
	t.check(u.home.players.size() == PLAYERS, "three players")
	ms = [u]
	var to: int = u.target()
	spots = u.good_spots(to, 0)
	t.check(spots.size() > 1, "%d places to land" % spots.size())
	for pid in PLAYERS:
		if Pad.of(u.home, pid).is_empty():
			_build(u.home, pid, "warehouse")
			_build(u.home, pid, Pad.KIND)
		t.check(Pad.of(u.home, pid).size() == 1, "player %d has a launch pad" % pid)
		_fill(u, u.HOME, pid)
	var rounds := 0
	while int(n.get("trips", 0)) < TRIPS and rounds < ROUNDS and bad == 0:
		rounds += 1
		_steps(rng.randi_range(0, 10) if rng.randi_range(0, 199) > 0 else 600)
		_supply()
		_come_and_go()
		_nights(to)
		_room_again()
		_turn(rng.randi_range(0, PLAYERS - 1), to)
		if rounds % 3000 == 0:
			print("SPACEWIRE TRIPS round %d: %d trips, %d launches, %d refused, %d sent on; towns %s; ships %s" % [rounds,
				int(n.get("trips", 0)), int(n.get("launch", 0)), int(n.get("launch refused", 0)), int(n.get("sent on", 0)),
				range(PLAYERS).map(func(p): return [ms[0].population(p, ms[0].HOME), ms[0].population(p, to)]),
				ms[0].fleet.rows.map(func(q): return [int(q.pid), int(q.ph), int(q.from), (q.load as Dictionary).size()])])
			print("SPACEWIRE TRIPS round %d: stores at home %s; refused %s" % [rounds, range(PLAYERS).map(_store), whys])
	_same("at the end")
	if bad == 0:
		_steps(2000)
		_same("2000 ticks later")
	u = ms[0]
	for id: int in u.ids:
		t.check(Census.books(u.bodies[id]) == "", "books of planet %d: %s" % [id, Census.books(u.bodies[id])])
	dig = ShipTest._mix(dig, F._hash(u).hash())
	var names: Array = n.keys()
	names.sort()
	print("SPACEWIRE TRIPS rounds=%d tick=%d %d ms" % [rounds, u.tick, Time.get_ticks_msec() - ms0])
	for i in range(0, names.size(), 14):
		print("SPACEWIRE TRIPS %s" % ", ".join(names.slice(i, i + 14).map(func(k): return "%s %d" % [k, int(n[k])])))
	for op: String in whys:
		for why: String in whys[op]:
			print("SPACEWIRE TRIPS %s refused %d: %s" % [op, whys[op][why], why])
	print("SPACEWIRE TRIPS digest=%d lost or doubled=%d" % [dig, bad])
	t.check(int(n.get("trips", 0)) >= TRIPS, "only %d trips" % int(n.get("trips", 0)))
	for k: String in ["sleeps", "wakes", "machines joined", "hosts changed", "lost", "rocket gone", "leaves in the ship", "joins in the ship",
			"hero alone", "sent on", "town obeyed", "order that waits", "unload", "land", "name", "landed offline", "landed people", "landed squads", "landed goods", "landed heroes", "launch refused", "load refused"]:
		t.check(int(n.get(k, 0)) >= 10, "too few of '%s': %d" % [k, int(n.get(k, 0))])
	ms = []
