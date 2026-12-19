extends RefCounted
## lane navy-n12: the real parts route behind a ship / plane recruit, for one soak player's own colony.
## A recruit takes its kit from the armoury (patrol_boat: Hull light + Marine engine + Cartridges; fighter: Airframe +
## Aero engine + Cartridges). Nothing gives those parts: the colony crafts them. So, like a player (and like
## tools/qa/navy_n14_qa.gd), through real commands only:
##   place a power pole with room round it, then a vehicle factory, an arms factory and 4 coal generators in its reach
##   (sandbox + instant: they finish at once and the sandbox keeps the inputs and coal topped up), staff them
##   (set_workers), queue the part rows (arms_order add), wait, then recruit at the dock / airport (recruit).
## A recruit counts only when its kit left the armoury (the parts total dropped) after the command: army_spawn never
## touches parts, so the admin's spawned fleet cannot pass for a recruit.
## Lines (through the driver's _say): "craft <what>" (each step, refusals, a 30 s status while waiting).

const Commands = preload("res://sim/commands.gd")
const AD = preload("res://sim/army/army_defs.gd")
const Defs = preload("res://sim/defs.gd")
const DT = preload("res://sim/transport/defs_transport.gd")

## [item, n, keep]. Smoke3-5: the parts rows overshot (every worker takes the first row that wants work) while the
## admin-spawned army drew the armoury's cartridges to 0 (a 6-cartridge row was used up and dropped), so no kit was
## ever whole. Now each part row keeps 1 in stock (a refused or lost recruit gets another kit) and the cartridge row
## comes LAST with a keep, so the arms factory keeps refilling it after the parts are made.
const ROWS := [[AD.Arm.HULL_LIGHT, 1, 1], [AD.Arm.ENGINE_MARINE, 1, 1], [AD.Arm.AIRFRAME, 1, 1],
	[AD.Arm.AERO_ENGINE, 1, 1], [AD.Arm.CARTRIDGES, 20, 80]]
const WORKERS := {"vf": 4, "af": 2}   # re-sent while waiting when a factory is short (smoke4: p1's vf sat at w=0)
const MAX_TRIES := 10
const KITS := {"patrol_boat": [AD.Arm.HULL_LIGHT, AD.Arm.ENGINE_MARINE, AD.Arm.CARTRIDGES],
	"fighter": [AD.Arm.AIRFRAME, AD.Arm.AERO_ENGINE, AD.Arm.CARTRIDGES]}
const GENS := 4
const POLE_SCAN := 24          # pole candidates checked per step (each costs a few hundred placement checks)
const STEP_S := 2.0

var say: Callable
var role := ""
var stage := "pole"            # pole -> vf -> af -> gens -> staff -> order -> wait -> done
var next_t := 0.0
var cand: Array = []           # pole candidates still to check
var cand_built := false
var pp := Vector2i(-1, -1)     # the pole tile
var ids := {}                  # "pole" / "vf" / "af" -> building id; "gens" -> [ids]
var placed_at := {}            # what -> tile we sent a place for (found back by kind + tile)
var gens_sent := 0
var pole_t := 0.0
var fails := 0
var gen_t := {}                # "genN" -> when its place was sent
var next_status := 0.0
var pending := {}              # cls -> [sent_at, parts total before]
var tried := {}                # cls -> recruit sends
var recruited := {}            # cls -> count (parts left the armoury)
var out: Array = []            # [cmd, tag] for the driver's send queue

func _init(p_say: Callable, p_role: String) -> void:
	say = p_say
	role = p_role

func _say(what: String) -> void:
	say.call("ev role=%s craft %s" % [role, what])

## Own building of `kind` whose origin is `t` (0 = none yet).
static func _find(c, kind: String, t: Vector2i) -> int:
	for b in c.buildings:
		if String(b.kind) == kind and int(b.x) == t.x and int(b.y) == t.y:
			return int(b.id)
	return 0

static func _foot_dist(kind: String, x: int, y: int, p: Vector2i) -> int:
	var sz: Vector2i = Defs.bdef(kind).size
	var dx := maxi(0, maxi(x - p.x, p.x - (x + sz.x - 1)))
	var dy := maxi(0, maxi(y - p.y, p.y - (y + sz.y - 1)))
	return maxi(dx, dy)

## The free spot for `kind` nearest pole tile p, its footprint within the pole's reach ((-1, -1) = none).
static func _near(s, me: int, kind: String, p: Vector2i) -> Vector2i:
	var reach: int = Defs.POLE_REACH
	var cs: Array = []
	for dy in range(-reach - 4, reach + 2):
		for dx in range(-reach - 4, reach + 2):
			var t := Vector2i(posmod(p.x + dx, Defs.WORLD_W), p.y + dy)
			if _foot_dist(kind, p.x + dx, p.y + dy, p) <= reach:
				cs.append(t)
	cs.sort_custom(func(a, b): return a.distance_squared_to(p) < b.distance_squared_to(p))
	for t in cs:
		if s.placement_error_for(kind, t.x, t.y, me) == "":
			return t
	return Vector2i(-1, -1)

## Pole tile t has room for both factories and a generator (placement checks only).
static func _room(s, me: int, t: Vector2i) -> bool:
	for kind in ["vehicle_factory", "arms_factory", "coal_generator"]:
		if _near(s, me, kind, t).x < 0:
			return false
	return true

func _place(s, kind: String, t: Vector2i, tag: String) -> void:
	out.append([Commands.place(s.tick, kind, t.x, t.y), "craft:place:" + tag])
	placed_at[tag] = t

## Once per frame from the driver (p0 / p1, own colony, sandbox on). Returns commands to queue.
func step(s, me: int, now: float, ports: Dictionary) -> Array:
	out = []
	if now < next_t:
		return out
	next_t = now + STEP_S
	var c = s.players[me].colony
	if stage == "pole" and not placed_at.has("pole"):   # a rejoin (new process): reuse the factories already built
		var have := {}
		for b in c.buildings:
			if String(b.kind) in ["vehicle_factory", "arms_factory"] and not have.has(String(b.kind)):
				have[String(b.kind)] = int(b.id)
		if have.size() == 2:
			ids.vf = have.vehicle_factory
			ids.af = have.arms_factory
			stage = "wait" if c.arms.queue_size() > 0 else "order"
			next_status = now + 30.0
			_say("factories already built (vf %d af %d, queue %d): %s" % [ids.vf, ids.af, c.arms.queue_size(), stage])
			return out
	match stage:
		"pole":
			if placed_at.has("pole"):
				ids.pole = _find(c, "power_pole", placed_at.pole)
				if ids.pole != 0:
					_say("pole %d at %s" % [ids.pole, str(pp)])
					stage = "vf"
				elif now - pole_t > 20.0:
					_say("pole at %s never appeared; scanning again" % str(pp))
					placed_at.erase("pole")
				return out
			if not cand_built:
				cand_built = true
				var h: Vector2i = c.home
				for d in range(12, 40, 2):
					for dy in range(-d, d + 1, 2):
						for dx in range(-d, d + 1, 2):
							if maxi(absi(dx), absi(dy)) == d:
								cand.append(Vector2i(posmod(h.x + dx, Defs.WORLD_W), h.y + dy))
			var n := 0
			while not cand.is_empty() and n < POLE_SCAN:
				n += 1
				var t: Vector2i = cand.pop_front()
				if t.y < 4 or t.y > Defs.WORLD_H - 5 or s.placement_error_for("power_pole", t.x, t.y, me) != "":
					continue
				if _room(s, me, t):
					pp = t
					_place(s, "power_pole", t, "pole")
					pole_t = now
					return out
			if cand.is_empty():
				stage = "failed"
				_say("FAILED no power pole spot with room for the factories")
		"vf", "af":
			var kind := "vehicle_factory" if stage == "vf" else "arms_factory"
			if placed_at.has(stage):
				var id := _find(c, kind, placed_at[stage])
				if id != 0:
					ids[stage] = id
					_say("%s %d at %s" % [kind, id, str(placed_at[stage])])
					stage = "af" if stage == "vf" else "gens"
				elif now - float(gen_t.get(stage, now)) > 15.0:
					fails += 1
					_say("%s at %s never appeared (fail %d)" % [kind, str(placed_at[stage]), fails])
					placed_at.erase(stage)
					if fails >= 4:
						stage = "failed"
				return out
			var t := _near(s, me, kind, pp)
			if t.x < 0:
				stage = "failed"
				_say("FAILED no %s spot in the pole's reach at %s" % [kind, str(pp)])
				return out
			_place(s, kind, t, stage)
			gen_t[stage] = now
		"gens":
			var have: Array = []
			var waiting := false
			for k in placed_at:
				if String(k).begins_with("gen"):
					var id := _find(c, "coal_generator", placed_at[k])
					if id != 0:
						have.append(id)
					elif now - float(gen_t.get(k, 0.0)) < 10.0:
						waiting = true
			if have.size() >= GENS or (gens_sent >= GENS + 4 and not waiting):
				ids.gens = have
				if have.is_empty():
					stage = "failed"
					_say("FAILED no coal generator in the pole's reach (sent %d)" % gens_sent)
				else:
					_say("generators %s (sent %d)" % [str(have), gens_sent])
					stage = "staff"
				return out
			if waiting:
				return out
			var t := _near(s, me, "coal_generator", pp)
			if t.x < 0:
				gens_sent = GENS + 4
				return out
			var key := "gen%d" % gens_sent
			_place(s, "coal_generator", t, key)
			gen_t[key] = now
			gens_sent += 1
		"staff":
			for id in ids.gens:
				out.append([Commands.set_workers(s.tick, int(id), 1), "craft:workers"])
			out.append([Commands.set_workers(s.tick, int(ids.vf), int(WORKERS.vf)), "craft:workers"])
			out.append([Commands.set_workers(s.tick, int(ids.af), int(WORKERS.af)), "craft:workers"])
			_say("staffed vf %d af %d gens %d" % [int(ids.vf), int(ids.af), ids.gens.size()])
			stage = "order"
		"order":
			for r in ROWS:
				out.append([Commands.arms_order(s.tick, "add", {"item": int(r[0]), "n": int(r[1]), "keep": int(r[2])}), "craft:arms_order"])
			_say("queued %d part rows" % ROWS.size())
			stage = "wait"
			next_status = now + 30.0
		"wait":
			_recruits(s, c, me, now, ports)
			if now >= next_status:
				next_status = now + 30.0
				for k in WORKERS:
					var fb = c.building(int(ids[k]))
					if fb != null and int(fb.workers) < int(WORKERS[k]):
						out.append([Commands.set_workers(s.tick, int(ids[k]), int(WORKERS[k])), "craft:workers"])
				var tot: Array = []
				for r in ROWS:
					tot.append("%s=%d" % [AD.Arm.keys()[int(r[0])], c.arms.total(int(r[0]))])
				_say("status %s queue=%d vf='%s' af='%s' recruited=%s" % [" ".join(tot), c.arms.queue_size(),
					_status(c, int(ids.vf)), _status(c, int(ids.af)), str(recruited)])
	return out

static func _status(c, id: int) -> String:
	var b = c.building(id)
	if b == null:
		return "gone"
	return "w=%d %s" % [int(b.workers), c.building_status(b)]

func _have_kit(c, cls: String) -> bool:
	for it in KITS[cls]:
		if c.arms.total(int(it)) < 1:
			return false
	return true

func _recruits(s, c, me: int, now: float, ports: Dictionary) -> void:
	for cls in KITS:
		var first: int = int(KITS[cls][0])
		if pending.has(cls):
			var p: Array = pending[cls]
			if now - float(p[0]) < 12.0:
				continue
			pending.erase(cls)
			var took := false
			for it in KITS[cls]:
				took = took or c.arms.total(int(it)) < int(p[2].get(int(it), 0))
			if took:
				recruited[cls] = int(recruited.get(cls, 0)) + 1
				_say("recruited %s (%s %d -> %d)" % [cls, AD.Arm.keys()[first], int(p[1]), c.arms.total(first)])
			else:
				_say("recruit %s did not take its kit (%s %d -> %d)" % [cls, AD.Arm.keys()[first], int(p[1]), c.arms.total(first)])
			continue
		if int(recruited.get(cls, 0)) >= 1 or int(tried.get(cls, 0)) >= MAX_TRIES or not _have_kit(c, cls):
			continue
		# Smoke4/5: the fighter went to airport[0], whose 3 berths held the admin's planes + the cargo plane
		# ("no free berth (3 of 3 taken)"), 4 times, then gave up. Recruit at a port with a free berth; a full set
		# of ports costs no try (wait for one to free up).
		var kinds: Array = [DT.P_DOCK, DT.P_HARBOUR] if cls == "patrol_boat" else [DT.P_AIRPORT]
		var bid := 0
		var full := 0
		for k in kinds:
			for pt in ports[k]:
				if bid != 0:
					break
				if s.transport.berths_taken(s, int(pt.id)) >= int(DT.PORT_BERTHS[k]):
					full += 1
					continue
				bid = int(pt.bid)
		if bid == 0:
			if full > 0 and now >= float(tried.get(cls + ":full_t", 0.0)):
				tried[cls + ":full_t"] = now + 60.0
				_say("recruit %s waits: every port's berths are taken (%d full)" % [cls, full])
			continue
		tried[cls] = int(tried.get(cls, 0)) + 1
		var before := {}
		for it in KITS[cls]:
			before[int(it)] = c.arms.total(int(it))
		pending[cls] = [now, c.arms.total(first), before]
		out.append([Commands.recruit(s.tick, bid, cls, 1), "recruit:" + cls])
		_say("recruit %s at port bid %d (try %d)" % [cls, bid, int(tried[cls])])

func ships() -> int:
	return int(recruited.get("patrol_boat", 0))

func planes() -> int:
	return int(recruited.get("fighter", 0))
