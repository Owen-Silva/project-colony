extends RefCounted
## Trade deals between two friends and one-time map sharing (civs-b1, multiplayer, PROTO 10). One command, "deal"
## {op: offer | accept | decline | withdraw | counter}; an offer walks to the other colony as a letter (sim/letters.gd),
## waits WAIT ticks for an answer, and when it goes through both sides' goods leave in the same tick, each with its own
## courier. sim.deals stays null until the first "deal" command; saved ("deals") and hashed only once a deal exists, so
## games without deals save and hash as before.
##
## THE READ API BELOW IS FROZEN (net/MP_CONTRACT.md "Deals"): the screen reads these, it never writes into a record.
##
## deal: {id, state, made, at (tick the offer arrived, -1 before), until (tick a waiting offer lapses), letter (the
##   letter that carries the offer), prev, next (the deal this one counters / was countered by, 0 = none), mode,
##   parties: [offerer, receiver]} + route, pts (the offerer's planned way, internal, dropped once answered)
## party: {pid, res (-1 none), n, map, goods "none" | "road" | "here" | "lost", letter, got (-1 before arrival)}
## state: "sent" (offer on the road), "waiting", "agreed" (goods on the road), "done", "declined", "countered",
##   "withdrawn", "lapsed", "lost" (the offer never arrived), "void" (a side started over)

const Defs = preload("res://sim/defs.gd")
const Letters = preload("res://sim/letters.gd")
const Commands = preload("res://sim/commands.gd")
const Explore = preload("res://sim/explore.gd")
const CourierRoute = preload("res://sim/courier_route.gd")
const DT = preload("res://sim/transport/defs_transport.gd")
const Lines = preload("res://sim/transport/lines.gd")
const Cargo = preload("res://sim/transport/cargo.gd")

const WAIT_DAYS := 3                      # in-game days an offer waits after it arrives
const WAIT := WAIT_DAYS * Defs.DAY_TICKS
const MAX_OPEN := 3                       # open offers (on the road or waiting) per sender
const KEEP := 20                          # answered deals kept per player; open and agreed ones are never dropped
const FAR := 1 << 50
const MAX_ID := 2147483647
const MAX_PTS := 4096                     # way points looked at in one command (Lines checks the real limit)
const COPY_CHUNKS := 1000                 # map chunks copied per tick (a small map is there in the accept's own tick)
const STATES := ["sent", "waiting", "agreed", "done", "declined", "countered", "withdrawn", "lapsed", "lost", "void"]
const GOODS := ["none", "road", "here", "lost"]
const OPS := ["offer", "accept", "decline", "withdraw", "counter"]

const T_BAD := "That isn't a deal."
const T_NONE := "There is no such offer."
const T_EMPTY := "The deal is empty: pick goods or a map."

var deals: Array = []                     # id order
var next_id := 1
## Maps being copied, first in first served: {to, from (pids), keys (the giver's explored chunks at the accept, sorted), i
## (next one)}. Saved and hashed while there are any, so a player who joins in between goes on at the same chunk.
var copies: Array = []
var next_due := FAR                       # tick step() has work: a map to copy, a waiting offer lapses (derived)
var version := 0                          # view-only
var _rh := {}                             # deal id -> hash of route + pts (derived)

# --- read API ------------------------------------------------------------------------------------------------------

## Every deal pid may see, newest first. An offer that has not reached its receiver is not theirs to see.
func list_for(pid: int) -> Array:
	var out: Array = []
	for i in range(deals.size() - 1, -1, -1):
		if _sees(deals[i], pid):
			out.append(deals[i])
	return out

## Offers waiting for pid's answer, newest first.
func incoming(pid: int) -> Array:
	return list_for(pid).filter(func(d): return String(d.state) == "waiting" and int(d.parties[1].pid) == pid)

## pid's own open offers (on the road or waiting), newest first.
func outgoing(pid: int) -> Array:
	return list_for(pid).filter(func(d): return is_open(d) and int(d.parties[0].pid) == pid)

func open_count(pid: int) -> int:
	var n := 0
	for d in deals:
		if is_open(d) and int(d.parties[0].pid) == pid:
			n += 1
	return n

func deal(id: int) -> Dictionary:
	for d in deals:
		if int(d.id) == id:
			return d
	return {}

## Ticks until a waiting offer lapses (0 = not waiting).
func left(d: Dictionary, tick: int) -> int:
	if rests(d):
		return -1 - int(d.until)
	return maxi(0, int(d.until) - tick) if String(d.get("state", "")) == "waiting" else 0

## A waiting offer whose receiver is offline: its clock stands still, with -1 - until ticks left.
static func rests(d: Dictionary) -> bool:
	return String(d.get("state", "")) == "waiting" and int(d.until) < 0

## Player pid comes or goes (Sim, "player_online" / "player_offline"): the clocks of the offers he got go on or stand still.
func presence(pid: int, online: bool, now: int) -> void:
	for d in deals:
		if String(d.state) == "waiting" and int(d.parties[1].pid) == pid and rests(d) == online:
			d.until = now - 1 - int(d.until)                 # until <-> -1 - ticks left: the same sum both ways
	_reschedule()

## After a load: in a world from before v0.3.1 the clock of an offer ran on while its receiver was offline. It stands
## still from here, with what it had left. (An offer that rests already is left alone: a newer save is unchanged.)
## SPACE: a player who is in the game with his hero on another planet is not `present` here, but his clocks run.
func load_rest(sim) -> void:
	for p in sim.players:
		if not p.present and not (sim.relations != null and sim.relations.is_on(p.pid)):
			presence(p.pid, false, sim.tick)

static func mine(d: Dictionary, pid: int) -> Dictionary:
	for q in d.get("parties", []):
		if int(q.pid) == pid:
			return q
	return {}

static func theirs(d: Dictionary, pid: int) -> Dictionary:
	if mine(d, pid).is_empty():
		return {}
	for q in d.parties:
		if int(q.pid) != pid:
			return q
	return {}

static func is_open(d: Dictionary) -> bool:
	var s := String(d.get("state", ""))
	return s == "sent" or s == "waiting"

## "You give 10 stone. Sam gives 20 logs and a copy of their map."
static func terms_text(sim, d: Dictionary, pid: int) -> String:
	var a := mine(d, pid)
	var b := theirs(d, pid)
	if a.is_empty() or b.is_empty():
		return ""
	return Defs.one_words("You give " + _gives(a, "your") + ". " + _who_start(sim, int(b.pid)) + " gives " + _gives(b, "their") + ".")

static func state_text(sim, d: Dictionary, pid: int) -> String:
	var a := mine(d, pid)
	var b := theirs(d, pid)
	if a.is_empty() or b.is_empty():
		return ""
	var nm := _who(sim, int(b.pid))
	var at_start := _who_start(sim, int(b.pid))
	var own := int(d.parties[0].pid) == pid      # pid made the offer
	match String(d.state):
		"sent":
			return "Your courier is taking the offer to " + nm + "."
		"waiting":
			return "Waiting for " + nm + " to answer." if own else at_start + " is waiting for your answer."
		"agreed":
			return "Agreed. The goods are on the road."
		"done":
			if String(a.goods) == "lost" and String(b.goods) == "lost":
				return "Agreed, but the goods of both sides were lost on the road."
			if String(a.goods) == "lost":
				return "Agreed, but your goods were lost on the road."
			if String(b.goods) == "lost":
				return "Agreed, but the goods from " + nm + " were lost on the road."
			return "Done."
		"declined":
			return at_start + " turned the offer down." if own else "You turned the offer down."
		"countered":
			return at_start + " made another offer instead." if own else "You made another offer instead."
		"withdrawn":
			return "You took the offer back." if own else at_start + " took the offer back."
		"lapsed":
			return "The offer ran out."
		"lost":
			return "The offer was lost on the road."
	return "The offer ended when a colony started over."

## The words the sim would post for this "offer" command, "" when it would go through. Changes nothing.
func offer_refusal(sim, pid: int, cmd: Dictionary) -> String:
	var c := read(cmd)
	if c.is_empty() or String(c.op) != "offer":
		return T_BAD
	return String(_plan_offer(sim, pid, int(c.to), c).why)

## The same for accept, decline, withdraw and counter.
func answer_refusal(sim, pid: int, cmd: Dictionary) -> String:
	var c := read(cmd)
	if c.is_empty() or String(c.op) == "offer":
		return T_BAD
	return String(_plan_answer(sim, pid, c).why)

# --- the wire ------------------------------------------------------------------------------------------------------

## The command with only its known keys, every one type-checked ({} = not a deal command). The host's gate and the sim
## both read through this, so no field of a hostile command is used as it came.
static func read(cmd: Dictionary) -> Dictionary:
	var op = cmd.get("op")
	if typeof(op) != TYPE_STRING or not OPS.has(op):
		return {}
	var c := {"type": "deal", "op": op}
	if op == "offer":
		if not _int_in(cmd.get("to"), 0, 255):
			return {}
		c["to"] = int(cmd["to"])
	else:
		if not _int_in(cmd.get("id"), 1, MAX_ID):
			return {}
		c["id"] = int(cmd["id"])
	if op == "decline" or op == "withdraw":
		return c
	if op != "accept":
		for k in ["give", "want"]:
			var s = cmd.get(k, "")
			if typeof(s) != TYPE_STRING or (s as String).length() > 32:
				return {}
			c[k] = s
		for k in ["gn", "wn"]:
			if not _int_in(cmd.get(k, 0), -MAX_ID, MAX_ID):
				return {}
			c[k] = int(cmd.get(k, 0))
		for k in ["gmap", "wmap"]:
			var m = cmd.get(k, 0)
			if typeof(m) == TYPE_BOOL:
				m = 1 if m else 0
			if not _int_in(m, 0, 1):
				return {}
			c[k] = int(m)
	var rt = cmd.get("route", "")
	if typeof(rt) != TYPE_STRING or (rt as String).length() > CourierRoute.MAX_STEPS:
		return {}
	c["route"] = rt
	if not _int_in(cmd.get("mode", 0), DT.M_FOOT, DT.M_PLANE):
		return {}
	var mode := int(cmd.get("mode", 0))
	c["mode"] = mode
	c["pts"] = []
	if mode == DT.M_BARGE or mode == DT.M_SHIP:
		var raw = cmd.get("pts", [])
		if typeof(raw) != TYPE_ARRAY or (raw as Array).size() > MAX_PTS:
			return {}
		var pts: Array = []
		for e in raw:
			if typeof(e) == TYPE_VECTOR2I:
				pts.append([int(e.x), int(e.y)])
			elif typeof(e) == TYPE_ARRAY and e.size() == 2 and _int_in(e[0], -MAX_ID, MAX_ID) and _int_in(e[1], -MAX_ID, MAX_ID):
				pts.append([int(e[0]), int(e[1])])
			else:
				return {}
		c["pts"] = pts
	return c

static func _int_in(v, lo: int, hi: int) -> bool:
	if typeof(v) == TYPE_FLOAT:
		return is_finite(v) and v == floorf(v) and v >= float(lo) and v <= float(hi)
	return typeof(v) == TYPE_INT and v >= lo and v <= hi

# --- sim side ------------------------------------------------------------------------------------------------------

## Sim._run "deal". Every refusal is one event to p and changes nothing.
func apply(sim, p: int, cmd: Dictionary) -> void:
	var c := read(cmd)
	if c.is_empty():
		sim.event(T_BAD, p)
		return
	var op := String(c.op)
	var pl: Dictionary = _plan_offer(sim, p, int(c.to), c) if op == "offer" else _plan_answer(sim, p, c)
	if String(pl.why) != "":
		sim.event(String(pl.why), p)
		return
	match op:
		"offer":
			_send(sim, p, int(c.to), pl, 0)
		"counter":
			var d: Dictionary = pl.d
			var to := int(d.parties[0].pid)
			var id := _send(sim, p, to, pl, int(d.id))
			if id == 0:
				return
			d.next = id
			_close(d, "countered")
			sim.event(_who_start(sim, p) + " answered your offer with another one. It is on its way.", to)
		"decline":
			_close(pl.d, "declined")
			sim.event(_who_start(sim, p) + " turned down your offer.", int(pl.d.parties[0].pid))
		"withdraw":
			var was := String(pl.d.state)
			_close(pl.d, "withdrawn")
			if was == "waiting":
				sim.event(_who_start(sim, p) + " took their offer back.", int(pl.d.parties[1].pid))
		"accept":
			_go(sim, p, pl)
	_reschedule()

## Sim.step's gate: `tick >= deals.next_due`.
func step(sim) -> void:
	var now: int = sim.tick
	if not copies.is_empty():
		_copy(sim, COPY_CHUNKS)
	if now < _lapse_due():
		_due()
		return
	for d in deals.duplicate():
		if String(d.state) == "waiting" and not rests(d) and now >= int(d.until):
			var a := int(d.parties[0].pid)
			var b := int(d.parties[1].pid)
			if _absent(sim, b):                              # (a world from before v0.3.1: he was already away)
				d.until = -1 - WAIT
				continue
			_close(d, "lapsed")
			sim.event("Your offer to " + _who(sim, b) + " ran out.", a)
			sim.event("The offer from " + _who(sim, a) + " ran out.", b)
	_reschedule()

## Letters: a letter that belongs to a deal arrived (state "delivered") or was lost. Returns the recipient's news line
## for an offer ("" = the usual line).
func on_letter(sim, l: Dictionary, now: int) -> String:
	var d := deal(int(l.get("deal", 0)))
	if d.is_empty():
		return ""
	var here := String(l.state) == "delivered"
	var id := int(l.id)
	version += 1
	if id == int(d.letter):
		var a := int(d.parties[0].pid)
		var b := int(d.parties[1].pid)
		if here:
			d.at = now
			if String(d.state) != "sent":
				return _who_start(sim, a) + " sent you an offer, then took it back"
			d.state = "waiting"
			d.until = -1 - WAIT if _absent(sim, b) else now + WAIT
			_reschedule()
			return _who_start(sim, a) + " sent you an offer"
		if String(d.state) == "sent":
			_close(d, "lost")
			sim.event("Your offer to " + _who(sim, b) + " was lost on the road.", a)
		return ""
	for i in 2:
		var q: Dictionary = d.parties[i]
		if int(q.letter) != id or String(q.goods) != "road":
			continue
		q.goods = "here" if here else "lost"
		q.got = int(l.got) if here else 0
		if not here:
			var o := int(d.parties[1 - i].pid)
			var g := _goods(int(q.res), int(q.n))
			var were := "was" if int(q.n) == 1 else "were"
			sim.event("The " + g + " you sent " + _who(sim, o) + " for your deal " + were + " lost on the road.", int(q.pid))
			sim.event("The " + g + " from " + _who(sim, int(q.pid)) + " for your deal " + were + " lost on the road.", o)
	if String(d.state) == "agreed" and String(d.parties[0].goods) != "road" and String(d.parties[1].goods) != "road":
		_close(d, "done")
	return ""

## A restart of pid (Sim._rel_restart, before Letters.on_restart): every open offer pid is part of ends. Goods already
## on the road carry on (the old colony's own couriers are lost with it, by Letters).
func on_restart(sim, pid: int) -> void:
	for d in deals.duplicate():
		if not is_open(d) or mine(d, pid).is_empty():
			continue
		var o := int(theirs(d, pid).pid)
		var seen := _sees(d, o)
		_close(d, "void")
		if seen:
			sim.event("The offer between you and " + _who(sim, pid) + " ended: their colony started over.", o)
	if copies.any(func(m): return int(m.to) == pid or int(m.from) == pid):
		_copy(sim, FAR)                       # a map given before the restart is given in full: the old one goes now
	_reschedule()

func has_state() -> bool:
	return not deals.is_empty()

## Hashed state (ints only).
func canonical() -> Array:
	var a: Array = [next_id, deals.size()]
	for d in deals:
		a.append_array([int(d.id), STATES.find(String(d.state)), int(d.made), int(d.at), int(d.until), int(d.letter),
			int(d.prev), int(d.next), int(d.mode), _way_hash(d)])
		for q in d.parties:
			a.append_array([int(q.pid), int(q.res), int(q.n), 1 if bool(q.map) else 0, GOODS.find(String(q.goods)),
				int(q.letter), int(q.got)])
	for m in copies:
		a.append_array([int(m.to), int(m.from), int(m.i), m.keys.size(), hash(m.keys)])
		if not m.was.is_empty():              # only when the giver explored on in the meantime
			var w := _was_rows(m.was)
			a.append_array([w[0].size(), hash(w[0]), hash(w[1])])
	return a

func to_dict() -> Dictionary:
	var out: Array = []
	for d in deals:
		out.append((d as Dictionary).duplicate(true))
	var o := {"next_id": next_id, "deals": out}
	if not copies.is_empty():                 # only while a map is being copied
		o["copies"] = copies.map(func(m):
			var c := {"to": m.to, "from": m.from, "i": m.i, "keys": Explore._b64(m.keys)}
			if not m.was.is_empty():          # optional: absent = nothing explored since
				var w := _was_rows(m.was)
				c["was"] = [Explore._b64(w[0]), Explore._b64(w[1])]
			return c)
	return o

## A copy's `was` as [chunk keys, bits], in key order (a loaded game holds them in another order).
static func _was_rows(was: Dictionary) -> Array:
	var ks := PackedInt64Array(was.keys())
	ks.sort()
	var bits := PackedInt64Array()
	for ck in ks:
		bits.append(was[ck])
	return [ks, bits]

func from_dict(d: Dictionary, sim = null) -> void:
	deals.clear()
	_rh.clear()
	next_id = int(d.get("next_id", 1))
	for e in d.get("deals", []):
		var ps: Array = []
		for q in e.parties:
			ps.append({"pid": int(q.pid), "res": int(q.res), "n": int(q.n), "map": bool(q.map), "goods": String(q.goods),
				"letter": int(q.letter), "got": int(q.got)})
		var pts: Array = []
		for w in e.get("pts", []):
			pts.append([int(w[0]), int(w[1])])
		deals.append({"id": int(e.id), "state": String(e.state), "made": int(e.made), "at": int(e.at),
			"until": int(e.until), "letter": int(e.letter), "prev": int(e.prev), "next": int(e.next),
			"mode": int(e.mode), "parties": ps, "route": String(e.get("route", "")), "pts": pts})
	copies.clear()
	for m in d.get("copies", []):
		var was := {}
		var w: Array = m.get("was", [])
		if w.size() >= 2:
			var wk := Explore._unb64(String(w[0]))
			var wb := Explore._unb64(String(w[1]))
			for i in mini(wk.size(), wb.size()):
				was[wk[i]] = wb[i]
		copies.append({"to": int(m.to), "from": int(m.from), "i": int(m.i), "keys": Explore._unb64(String(m.keys)), "was": was})
	if sim != null:
		for m in copies:
			_watch(sim, int(m.from))
	_reschedule()

# --- internals -----------------------------------------------------------------------------------------------------

## What an offer or a counter would do: {why, leg, give: [res, n], want: [res, n], gmap, wmap, c}.
func _plan_offer(sim, pid: int, to: int, c: Dictionary) -> Dictionary:
	var out := {"why": "", "leg": {}, "give": [-1, 0], "want": [-1, 0], "c": c}
	if to == pid:
		out.why = "You can't make a deal with yourself."
		return out
	out.why = _gone(sim, pid, to)
	if out.why != "":
		return out
	for k in [["give", "gn"], ["want", "wn"]]:
		var rs := String(c[k[0]])
		var n := int(c[k[1]])
		if rs == "" and n == 0:
			continue
		if not Commands.GIFTABLE.has(rs):
			out.why = Letters.not_gift_text()
			return out
		if n < 0 or n > Letters.gift_cap(DT.M_SHIP):      # the largest cap; the mode's own is checked on its leg
			out.why = Letters.cap_text(DT.M_SHIP)
			return out
		if n > 0:
			out[k[0]] = [Defs.res_index(rs), n]
	if int(out.give[1]) == 0 and int(out.want[1]) == 0 and int(c.gmap) == 0 and int(c.wmap) == 0:
		out.why = T_EMPTY
		return out
	if open_count(pid) >= MAX_OPEN:
		out.why = "You already have %d offers open." % MAX_OPEN
		return out
	var leg := _leg(sim, pid, to, int(out.give[0]), int(out.give[1]), c, pid, false)
	out.why = leg.why
	out.leg = leg
	return out

## What an answer would do: {why, d} + the offer's plan for a counter, + legs [offerer's, accepter's] for an accept.
func _plan_answer(sim, pid: int, c: Dictionary) -> Dictionary:
	var out := {"why": "", "d": {}, "legs": [{}, {}]}
	var d := deal(int(c.id))
	if d.is_empty() or not _sees(d, pid):
		out.why = T_NONE
		return out
	var op := String(c.op)
	var own := int(d.parties[0].pid) == pid
	if own and op != "withdraw":
		out.why = "You can't answer your own offer."
		return out
	if not own and op == "withdraw":
		out.why = "Only the player who made an offer can take it back."
		return out
	if not is_open(d):
		out.why = _closed_text(sim, d, pid)
		return out
	if String(d.state) == "waiting" and not rests(d) and int(sim.tick) >= int(d.until):    # (its last tick: step() ends it later in this one)
		out.why = "That offer has run out."
		return out
	out.d = d
	if op == "decline" or op == "withdraw":
		return out
	var other := int(d.parties[0].pid)
	if op == "counter":
		out.merge(_plan_offer(sim, pid, other, c), true)
		return out
	out.why = _gone(sim, pid, other)
	if out.why != "":
		return out
	for i in 2:
		var q: Dictionary = d.parties[i]
		if int(q.res) < 0:
			continue
		var leg := _leg(sim, int(q.pid), int(d.parties[1 - i].pid), int(q.res), int(q.n), d if i == 0 else c, pid, true)
		out.legs[i] = leg
		if String(leg.why) != "":
			out.why = leg.why
			return out
	return out

## One courier from `from` to `to` by the way in w {route, mode, pts}, carrying n of res once the deal goes through.
## goods = check the stock too (an accept). v = who reads the refusal. Changes nothing.
func _leg(sim, from: int, to: int, res: int, n: int, w: Dictionary, v: int, goods: bool) -> Dictionary:
	var out := {"why": "", "pre": "", "mode": int(w.mode), "route": PackedInt32Array(), "wet": PackedByteArray(),
		"vr": {}, "fuel": 0, "a": null}
	var own := from == v
	var nm := _who(sim, from)
	var at_start := _who_start(sim, from)
	var tn := _who(sim, to)
	var col = sim.player(from).colony
	var home: Vector2i = sim.player(to).colony.home
	if goods:
		var free: int = Letters.gift_free(col, res)
		if free < n:
			out.why = ("You have " if own else at_start + " has ") + "%s, the deal needs %d." % [Defs.counted(free, res), n]
			return out
	var mode := int(w.mode)
	var tr = sim.get("transport")
	if mode != DT.M_FOOT:
		var rc: int = Lines.R_NO_PORT
		if tr != null:
			out.vr = tr._letter(sim, from, to, mode, n, w.pts)
			rc = int(out.vr.reason)
		if rc == Lines.R_THEIR_PORT:              # as a letter: no port of the kind there, so it goes on foot
			out.pre = Letters.their_port_text(tn, mode)
			mode = DT.M_FOOT
			out.vr = {}
		elif rc == Lines.R_NO_PORT or rc == Lines.R_MODE:
			out.why = Letters.no_port_text(mode) if own else at_start + " has no %s to send a %s from." % [Letters.port_word(mode), Letters.mode_word(mode)]
			return out
		elif rc != Lines.R_OK and rc != Lines.R_GIFT:
			out.why = Letters.route_text(rc, mode) if own else "The %s can't leave " % Letters.mode_word(mode) + nm + "'s colony. " + Letters.route_text(rc, mode)
			return out
	out.mode = mode
	var sp := String(out.pre) + " " if out.pre != "" else ""
	if n > Letters.gift_cap(mode):
		out.why = sp + Letters.cap_text(mode)
		return out
	if mode == DT.M_PLANE and res >= 0 and not DT.is_light(res):
		out.why = Letters.light_text()
		return out
	if _out(sim, from) >= Letters.MAX_OUT:
		out.why = sp + (Letters.couriers_text() if own else "All %d of " % Letters.MAX_OUT + nm + "'s couriers are already on the road.")
		return out
	if col.agents.size() <= 1:
		out.why = sp + (Letters.colonists_text() if own else at_start + "'s colony needs more than one colonist to spare a courier.")
		return out
	out.a = Letters._pick(col)
	if out.a == null:
		out.why = sp + ("You have no colonist free to be a courier." if own else at_start + " has no colonist free to be a courier.")
		return out
	if mode == DT.M_FOOT:
		var rt := String(w.route)
		if rt != "" and CourierRoute.check(col.home, rt, home):
			out.route = CourierRoute.decode(col.home, rt)
		if out.route.size() < 2:
			out.why = sp + (Letters.no_land_text(tn) if own else "No land route from " + nm + "'s colony to yours.")
			return out
		out.wet = CourierRoute.wet_of(sim.world, out.route)
		if CourierRoute.max_run(out.wet) > CourierRoute.SWIM_RUN:
			out.why = sp + "Too much open water between you and " + (tn if own else nm) + "."
			return out
		if out.wet.count(1) == 0:
			out.wet = PackedByteArray()
		return out
	var vpts := Letters._vessel_pts(tr, mode, out.vr, w.pts)
	out.route = CourierRoute.pts_keys(vpts)
	if out.route.size() < 2:
		out.why = Lines.reason_text(Lines.R_TAMPERED) + "."
		return out
	if mode == DT.M_PLANE:
		out.fuel = Letters.plane_fuel(vpts)
		var have: int = Letters.fuel_have(col)
		if have < int(out.fuel):
			out.why = Letters.fuel_text(int(out.fuel), have) if own else at_start + " has %d fuel, the plane needs %d." % [have, int(out.fuel)]
	return out

## Pay for a leg's plane. False = nothing was taken.
func _pay(sim, pid: int, leg: Dictionary) -> bool:
	var f := int(leg.get("fuel", 0))
	if f <= 0:
		return true
	if not Cargo.pay(sim, pid, [[Defs.Res.FUEL, f]], 1):
		return false
	sim.transport.burned += f                 # one fuel book for every plane (as a plane letter)
	return true

func _dispatch(sim, from: int, to: int, text: String, res: int, n: int, leg: Dictionary, id: int) -> int:
	if sim.letters == null:
		sim.letters = Letters.new()
	return sim.letters.dispatch(sim, from, to, text, res, n, int(leg.mode), leg.route, leg.wet, leg.vr, leg.a, String(leg.pre), id)

## The offer sets out. Returns the deal's id (0 = the plane's fuel could not be paid; nothing changed).
func _send(sim, p: int, to: int, pl: Dictionary, prev: int) -> int:
	var c: Dictionary = pl.c
	var leg: Dictionary = pl.leg
	if not _pay(sim, p, leg):
		sim.event(Letters.fuel_text(int(leg.fuel), Letters.fuel_have(sim.player(p).colony)), p)
		return 0
	var id := next_id
	next_id += 1
	var a := {"pid": p, "res": int(pl.give[0]), "n": int(pl.give[1]), "map": int(c.gmap) == 1, "goods": "none", "letter": 0, "got": -1}
	var b := {"pid": to, "res": int(pl.want[0]), "n": int(pl.want[1]), "map": int(c.wmap) == 1, "goods": "none", "letter": 0, "got": -1}
	var d := {"id": id, "state": "sent", "made": int(sim.tick), "at": -1, "until": -1, "letter": 0, "prev": prev, "next": 0,
		"mode": int(c.mode), "parties": [a, b], "route": String(c.route), "pts": c.pts}
	deals.append(d)
	d.letter = _dispatch(sim, p, to, "I give " + _gives(a, "my") + ". You give " + _gives(b, "your") + ".", -1, 0, leg, id)
	version += 1
	return id

## An accepted deal goes through: both sides were checked in full, so everything below happens in this one tick.
func _go(sim, p: int, pl: Dictionary) -> void:
	var d: Dictionary = pl.d
	var q: Array = d.parties
	var o := int(q[0].pid)
	if not _pay(sim, o, pl.legs[0]):
		sim.event(_who_start(sim, o) + " can't fuel the plane.", p)
		return
	if not _pay(sim, p, pl.legs[1]):
		var f := int((pl.legs[0] as Dictionary).get("fuel", 0))
		if f > 0:                             # the other plane never leaves: its fuel goes back
			Cargo.give_back(sim.player(o).colony, Defs.Res.FUEL, f)
			sim.transport.burned -= f
		sim.event(Letters.fuel_text(int(pl.legs[1].fuel), Letters.fuel_have(sim.player(p).colony)), p)
		return
	d.state = "agreed"
	d.route = ""
	d.pts = []
	_rh.erase(int(d.id))
	for i in 2:
		if int(q[i].res) < 0:
			continue
		q[i].goods = "road"
		q[i].letter = _dispatch(sim, int(q[i].pid), int(q[1 - i].pid), "For our deal.", int(q[i].res), int(q[i].n), pl.legs[i], int(d.id))
	sim.event(_who_start(sim, p) + " accepted your offer. " + terms_text(sim, d, o), o)
	for i in 2:
		if bool(q[i].map):                    # one copy, now: neither side keeps seeing what the other explores later
			_share(sim, int(q[i].pid), int(q[1 - i].pid))
			sim.event(_who_start(sim, int(q[i].pid)) + " shared a map with you.", int(q[1 - i].pid))
	var left := 0
	for m in copies:
		left += m.keys.size() - int(m.i)
	if left > 0 and left <= COPY_CHUNKS:
		_copy(sim, left)
	_due()
	if String(q[0].goods) != "road" and String(q[1].goods) != "road":
		_close(d, "done")
	version += 1

## `from`'s map goes to `to`: the chunks explored now. Sorted, because a loaded game holds them in another order.
## A big map is copied over ticks; `was` keeps the bits of every chunk `from` explores more of before its turn comes, so
## `to` gets the cells known at acceptance and no others (their terrain is the one `from` knows when the chunk is copied).
func _share(sim, from: int, to: int) -> void:
	var ks := PackedInt64Array(sim.player(from).explore.masks.keys())
	ks.sort()
	copies.append({"to": to, "from": from, "keys": ks, "i": 0, "was": {}})
	_watch(sim, from)

## `from`'s explore writes into the `was` of every copy still being made of its map.
func _watch(sim, from: int) -> void:
	var p = sim.player(from)
	if p != null:
		p.explore.giving = copies.filter(func(m): return int(m.from) == from)

## The next n chunks of the maps being copied.
func _copy(sim, n: int) -> void:
	while n > 0 and not copies.is_empty():
		var m: Dictionary = copies[0]
		var to = sim.player(int(m.to))
		var from = sim.player(int(m.from))
		var i := int(m.i)
		var end := mini(i + n, m.keys.size())
		if to != null and from != null:
			to.explore.copy_chunks(sim.world, from.explore, m.keys, i, end, m.was)
		n -= end - i
		m.i = end
		if end >= m.keys.size():
			copies.pop_front()
			_watch(sim, int(m.from))

## The host banned pid: the open offers made to him and by him end, and the other side hears it.
func banned(sim, pid: int) -> void:
	var any := false
	for d in deals.duplicate():
		var a := int(d.parties[0].pid)
		var b := int(d.parties[1].pid)
		if is_open(d) and (a == pid or b == pid):
			any = true
			_close(d, "lapsed")
			sim.event(("Your offer to %s ended: that player is banned." if b == pid else "The offer from %s ended: that player is banned.") % _who(sim, pid), a if b == pid else b)
	if any:
		_reschedule()

func _close(d: Dictionary, st: String) -> void:
	d.state = st
	d.route = ""
	d.pts = []
	_rh.erase(int(d.id))
	for q in d.parties:
		_trim(int(q.pid))
	version += 1

## Keep the newest KEEP answered deals pid is part of.
func _trim(pid: int) -> void:
	var cnt := 0
	for i in range(deals.size() - 1, -1, -1):
		var d: Dictionary = deals[i]
		if is_open(d) or String(d.state) == "agreed" or mine(d, pid).is_empty():
			continue
		cnt += 1
		if cnt > KEEP:
			deals.remove_at(i)

func _reschedule() -> void:
	_due()
	version += 1

func _due() -> void:
	next_due = 0 if not copies.is_empty() else _lapse_due()

## Tick the first waiting offer lapses.
func _lapse_due() -> int:
	var due := FAR
	for d in deals:
		if String(d.state) == "waiting" and not rests(d):
			due = mini(due, int(d.until))
	return due

static func _absent(sim, pid: int) -> bool:
	var p = sim.player(pid)
	return p != null and not sim.online(pid)   # (SPACE: his hero may be on another planet)

static func _sees(d: Dictionary, pid: int) -> bool:
	return int(d.parties[0].pid) == pid or (int(d.parties[1].pid) == pid and int(d.at) >= 0)

func _way_hash(d: Dictionary) -> int:
	var id := int(d.id)
	if not _rh.has(id):
		var h: int = Letters._shash(String(d.route))
		for w in d.pts:
			h = ((h * 31 + int(w[0])) % Letters.HASH_P * 31 + int(w[1])) % Letters.HASH_P
		_rh[id] = h
	return _rh[id]

## "" when both colonies stand, else why no deal can be made between them.
static func _gone(sim, pid: int, other: int) -> String:
	var me = sim.player(pid)
	var ot = sim.player(other)
	if me == null or me.colony == null or bool(me.defeated):
		return "Your colony has fallen."
	if ot == null or ot.colony == null:
		return "There is no such player to deal with."
	if bool(ot.defeated):
		return _who_start(sim, other) + "'s colony has fallen."
	return ""

static func _closed_text(sim, d: Dictionary, pid: int) -> String:
	match String(d.state):
		"agreed", "done":
			return "That deal is already agreed."
		"declined":
			return "That offer was already turned down."
		"countered":
			return "That offer was already answered with another one."
		"withdrawn":
			return _who_start(sim, int(d.parties[0].pid)) + " took that offer back." if int(d.parties[0].pid) != pid else "You already took that offer back."
		"lapsed":
			return "That offer has run out."
		"lost":
			return "That offer was lost on the road."
	return "That offer ended when a colony started over."

static func _out(sim, pid: int) -> int:
	return int(sim.letters.out_count(pid)) if sim.letters != null else 0

static func _who(sim, pid: int) -> String:
	return Letters.who(sim.player(pid))

## The same at the start of a sentence: a player without a name is "Another player". A name stays as it was typed.
static func _who_start(sim, pid: int) -> String:
	return Letters.who_start(_who(sim, pid))

static func _res_word(res: int) -> String:
	return String(Defs.RES_IDS[res]).replace("_", " ")

## Part of a deal's letter, which is saved and hashed: "1 logs" stays here, Defs.one_words puts it right on screen.
static func _goods(res: int, n: int) -> String:
	return "%d %s" % [n, _res_word(res)]

## "10 stone and a copy of my map" / "nothing".
static func _gives(q: Dictionary, whose: String) -> String:
	var s := _goods(int(q.res), int(q.n)) if int(q.res) >= 0 else ""
	if bool(q.map):
		s += (" and " if s != "" else "") + "a copy of " + whose + " map"
	return s if s != "" else "nothing"
