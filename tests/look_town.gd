extends RefCounted
## Lane look-pure: the same grown world twice. Both copies get the same commands and the same steps; between every two
## steps somebody reads everything the panels read (tests/look_reads.gd) in one of them. The worlds must stay equal.
## Used by tests/test_look_pure.gd (a short stretch) and tools/look_pure_long.gd (days, tools/qa/cloud_look_pure.sh).

const Sim = preload("res://sim/sim.gd")
const Defs = preload("res://sim/defs.gd")
const Commands = preload("res://sim/commands.gd")
const EconCmd = preload("res://sim/econ/commands_econ.gd")
const ArmyCmd = preload("res://sim/army/commands_army.gd")
const Player = preload("res://sim/player.gd")
const Trade = preload("res://sim/trade.gd")
const Levels = preload("res://sim/levels.gd")
const Families = preload("res://sim/families.gd")
const DC = preload("res://sim/citizens/defs_cit.gd")
const DevCity = preload("res://sim/dev_city.gd")
const CourierRoute = preload("res://sim/courier_route.gd")
const Reads = preload("res://tests/look_reads.gd")

const PLACE := ["house", "woodcutter", "storage", "farm", "quarry", "campfire"]
const PASS2 := 300          # every second staffing pass (host_colony.STAFF_TICKS 150)
const TAX := ["income", "profit", "sales", "land"]
const ORDERS := ["move", "hold", "patrol", "guard", "stop", "scout"]

var plain = null           # nobody looks at this one
var looked = null          # somebody has every panel open here
var reads = Reads.new()
var info := {}             # what DevCity.setup_new said
var sent := {}             # command type -> sent
var changed := {}          # command type -> times the looked copy's hash moved when it was applied
var bad_at := -1           # the tick after which the two first differed
var bad_what: Array = []   # where they differ (saved keys)
var step_usec := 0         # the plain copy's steps
var old_slots := false     # true = reads use the step's own answers, as before this lane (the check must then fail)
var _look = load("res://sim/look.gd") if ResourceLoader.exists("res://sim/look.gd") else null
var _site := [0, 0]        # last site placed, by player
var _up := 0               # last building told to upgrade
var camp := 0              # player 0's public woodcutter (the city's own camps all belong to families)
var at_line := 0           # times a site was placed on the staffing pass while the camp had hands and stood at its line

## The Developed city (chartered, every building, defences, all tech), a second player, armies on both sides; then
## saved once and loaded twice, so both copies start from the same bytes. "" when it worked.
func make(seed: int, families: int, run_econ: bool) -> String:
	Sim.citizens_new_worlds = true
	var s = Sim.new()
	s.new_game(seed)
	Sim.citizens_new_worlds = false
	s.enqueue(Commands.set_difficulty(0, Defs.Difficulty.CHILL))
	info = DevCity.setup_new(s, families, run_econ)
	var h: Vector2i = s.players[0].colony.home
	if s.add_player("Sam", "Free Folk", 1, s.find_landing(posmod(h.x + 400, Defs.WORLD_W), h.y)) == null:
		return "no second player"
	for pid in 2:
		var q: Vector2i = s.players[pid].colony.home
		for k in 2:
			var c := ArmyCmd.army_spawn(s.tick, "militia", Player.faction_of(pid), q.x + 4 + k * 3, q.y + 4, 6)
			s.enqueue(c)                       # a WORLD command: one with a "by" is refused
	s.enqueue(Commands.cheat(s.tick, "give", ["logs", 60], 1))
	s.enqueue(Commands.cheat(s.tick, "give", ["stone", 60], 1))
	var at: Vector3i = DevCity._spot(s, "woodcutter", h, 5, false)
	if at.x >= 0:
		camp = s.players[0].colony.place("woodcutter", at.x, at.y)
		s.players[0].colony.debug_complete(camp)
	if camp <= 0:
		return "no public woodcutter"
	for i in 5:
		s.step()
	var text := JSON.stringify(s.to_dict())
	plain = Sim.new()
	plain.from_dict(JSON.parse_string(text))
	looked = Sim.new()
	looked.from_dict(JSON.parse_string(text))
	if plain.state_hash() != looked.state_hash():
		return "the two loads differ"
	return ""

func _by(c: Dictionary, pid: int) -> Dictionary:
	c["by"] = pid
	return c

## `ticks` more steps; stops at the first difference. Hashes every `every` steps.
func run(ticks: int, every: int) -> bool:
	for i in ticks:
		var n: int = looked.tick
		if n % PASS2 == PASS2 - 10:
			_fill_camp()
		_do_look(n)
		var cmds := script_at(n)
		for c in cmds:
			var ty := String(c.type)
			if ty == "place" or ty == "cancel":
				_to_the_line()
				_do_look(n)
				var cb = looked.players[0].colony.building(camp)
				if n % PASS2 == PASS2 - 1 and cb != null and int(cb.workers) > 0:
					at_line += 1
			sent[ty] = int(sent.get(ty, 0)) + 1
			var was: int = looked.state_hash()
			looked.enqueue(c.duplicate(true))
			looked.apply_due()             # as net/lockstep.gd: the commands land first, the step follows
			plain.enqueue(c.duplicate(true))
			plain.apply_due()
			if looked.state_hash() != was:
				changed[ty] = int(changed.get(ty, 0)) + 1
			_after(c)
			_do_look(n + 7)                # a panel may also be drawn between the two
		looked.step()
		var t0 := Time.get_ticks_usec()
		plain.step()
		step_usec += Time.get_ticks_usec() - t0
		if i % every == every - 1 or i == ticks - 1 or not cmds.is_empty():
			if plain.state_hash() != looked.state_hash():
				bad_at = n
				_diff(plain.to_dict(), looked.to_dict(), "")
				return false
	return true

## Little wood in the public store and two hands at the public camp, in both copies: ten steps later a site is placed
## on the very step the staffing pass runs, with the store at the line (script_at, _to_the_line). An answer from before
## the command then sends one hand home; the right one keeps both.
func _fill_camp() -> void:
	for s in [plain, looked]:
		var c = s.players[0].colony
		if c.building(camp) != null:
			c.cit.pub[Defs.Res.LOGS] = 50
			c.set_workers(camp, 2)
			for a in c.agents:             # a small town has nobody free: the state hires
				if int(c.building(camp).workers) >= 2:
					break
				if int(a.b) != camp and Families.can_work(a) and (not c.cit_jobs or c.cit.jobs_qualifies(int(a.id), String(c.building(camp).kind))):
					c.cit.set_job(int(a.id), DC.Job.CREW, 0)
					c.set_workers(camp, 2)

## Every public store stands just where its public workers stop (host_colony._pub_line): the next site, placed or
## cancelled, moves that line, so an answer from before the command decides something else. The same goods in both.
func _to_the_line() -> void:
	for pid in 2:
		var c = looked.players[pid].colony
		if c.cit == null or c.cit_host == null:
			continue
		for r in [Defs.Res.LOGS, Defs.Res.STONE, Defs.Res.PLANKS]:
			var goods: int = c.cit_host.PUB_KEEP + c.cit_host._site_need(0, r) + 5   # someone may take one in the step
			c.cit.pub[r] = goods
			plain.players[pid].colony.cit.pub[r] = goods

func _do_look(n: int) -> void:
	if old_slots and _look != null:
		_look.on = _look.STEP
	reads.look(looked, n % 2, n / 2)
	if _look != null:
		_look.on = _look.LOOK

func _after(c: Dictionary) -> void:
	var pid := int(c.get("by", 0))
	if String(c.type) == "place":
		var bs: Array = looked.players[pid].colony.buildings
		_site[pid] = int(bs[-1].id) if not bs.is_empty() and not bool(bs[-1].done) else 0

func _diff(a, b, path: String) -> void:
	if bad_what.size() >= 12:
		return
	if a is Dictionary and b is Dictionary:
		for k in a:
			if not b.has(k):
				bad_what.append("%s/%s only plain" % [path, k])
			else:
				_diff(a[k], b[k], "%s/%s" % [path, k])
		for k in b:
			if not a.has(k):
				bad_what.append("%s/%s only looked" % [path, k])
	elif a is Array and b is Array and a.size() == b.size():
		for i in a.size():
			_diff(a[i], b[i], "%s[%d]" % [path, i])
	elif typeof(a) != typeof(b) or a != b:
		bad_what.append("%s %s | %s" % [path, str(a).left(60), str(b).left(60)])

# --- The script: both players play. Worked out from the looked copy only (that is one more way of looking). ------------

func script_at(n: int) -> Array:
	var out: Array = []
	var pid := (n / 60) % 2
	var k := n / 60
	if n % PASS2 == PASS2 - 1:
		_add(out, _place(n, 0, "storage"), 0)
		return out
	match n % 60:
		5:
			_add(out, _place(n, pid, String(PLACE[k % PLACE.size()])), pid)
		15:
			if k % 3 == 0 and _site[pid] > 0:
				_add(out, Commands.cancel(n, _site[pid]), pid)
		20:
			_add(out, _upgrade(n), 0)
		28:
			if k % 2 == 0 and _up > 0:
				_add(out, Commands.upgrade_cancel(n, _up, 0), 0)
		32:
			_add(out, _econ(n, k), 0)
		36:
			_add(out, _squads(n, k, pid), pid)
		41:
			_add(out, _research(n), 1)
		46:
			_add(out, _trade(n, k), k % 2)
		51:
			_add(out, _rules(n, k), 0)
		56:
			_add(out, _arms(n, k), 0)
	return out

func _add(out: Array, c: Dictionary, pid: int) -> void:
	if not c.is_empty():
		out.append(_by(c, pid))

func _place(n: int, pid: int, kind: String) -> Dictionary:
	var h: Vector2i = looked.players[pid].colony.home
	for r in range(5, 40, 3):
		for i in 16:
			var x := posmod(h.x + (i * 5 + n) % (2 * r + 1) - r, Defs.WORLD_W)
			for y in [h.y - r, h.y + r]:
				if looked.placement_error_for(kind, x, y, pid) == "":
					return Commands.place(n, kind, x, y)
	return {}

func _upgrade(n: int) -> Dictionary:
	var c = looked.players[0].colony
	_up = 0
	for i in c.buildings.size():
		var b: Dictionary = c.buildings[(i + n / 60 * 7) % c.buildings.size()]
		var to: int = Levels.lv(b) + 1
		if int(b.get("own", 0)) == 0 and Levels.can_upgrade(c, b, to) == "":
			_up = int(b.id)
			return Commands.upgrade(n, _up, to, 0)
	return {}

func _econ(n: int, k: int) -> Dictionary:
	match k % 5:
		0: return EconCmd.set_tax(n, String(TAX[(k / 5) % TAX.size()]), -1, 300 + (k * 100) % 900)
		1: return EconCmd.set_pub_wage(n, k % 3, 3 + k % 7)
		2: return EconCmd.set_benefit(n, 1 + k % 5)
		3: return EconCmd.set_rate(n, 200 + (k * 50) % 600)
	return EconCmd.set_min_wage(n, 1 + k % 4)

func _squads(n: int, k: int, pid: int) -> Dictionary:
	var a = looked.army
	var mine: Array = []
	for sq in a.squads.n:
		if a.squads.is_live(sq) and int(a.squads.faction[sq]) == Player.faction_of(pid):
			mine.append(sq)
	if mine.is_empty():
		return {}
	var sq: int = mine[(k / 2) % mine.size()]
	if k % 7 == 6:
		return ArmyCmd.squad_set(n, sq, "stance", k % 3)
	var h: Vector2i = looked.players[pid].colony.home
	return Commands.army_order(n, [sq], String(ORDERS[(k / 2) % ORDERS.size()]), posmod(h.x + (k * 5) % 40 - 20, Defs.WORLD_W),
		h.y + (k * 3) % 30 - 15)

func _research(n: int) -> Dictionary:
	var t = looked.players[1].colony.tech
	var free: Array = []
	for nd in t.nodes():
		if t.available(String(nd.id)):
			free.append(String(nd.id))
	return {} if free.is_empty() else Commands.research_set(n, free[(n / 60) % free.size()])

func _trade(n: int, k: int) -> Dictionary:
	var by := k % 2
	if looked.deals != null:
		for d in looked.deals.incoming(by):
			return Commands.deal_accept(n, int(d.id), _route(by, 1 - by))
	if k % 6 == 3:
		return Trade.cmd_policy(Defs.Res.LOGS, 20 + k % 50, k % 4 < 2, k % 3 == 0)
	if k % 6 == 0:
		return Commands.deal_offer(n, 1 - by, "logs", 5, "stone", 5, 0, 0, _route(by, 1 - by))
	return Commands.letter(n, 1 - by, "Look at this", "", 0, _route(by, 1 - by))

func _route(by: int, to: int) -> String:
	var p: Vector2i = looked.players[by].colony.home
	var q: Vector2i = looked.players[to].colony.home
	var keys := PackedInt32Array([p.y * Defs.WORLD_W + p.x])
	while p != q:
		p = Vector2i(posmod(p.x + signi(Defs.wrap_dx(q.x, p.x)), Defs.WORLD_W), p.y + signi(q.y - p.y))
		keys.append(p.y * Defs.WORLD_W + p.x)
	return CourierRoute.encode(keys)

func _rules(n: int, k: int) -> Dictionary:
	var bs: Array = looked.players[0].colony.buildings
	if bs.is_empty():
		return {}
	var id := int(bs[(k * 5) % bs.size()].id)
	match k % 3:
		0: return Commands.set_target(n, id, 20 + (k * 10) % 200)
		1: return Commands.set_priority(n, id, (k / 3) % 3)   # k % 3 is always 1 here, the default: it changed nothing
	return Commands.set_restock(n, id, 10 + k % 40)

func _arms(n: int, k: int) -> Dictionary:
	var m = looked.players[0].colony.get("arms_market")
	if m == null:
		return {}
	var day := n / Defs.DAY_TICKS
	return Commands.arms_request(n, "post", {"item": k % 12, "count": 2 + k % 5, "due_day": day + 3, "max_price": 0, "auto": true})
