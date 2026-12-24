extends RefCounted
## Letters and couriers (v0.2.0, multiplayer only). A player writes a letter (max 280 chars of plain
## text, optionally one gift bundle of a GIFTABLE resource, max GIFT_CAP units). A colonist leaves home as a
## courier, walks a land route to the recipient's colony, delivers, and walks home. Sim state: saved under
## the optional "letters" key and hashed only when there is something in it, so games without letters hash
## exactly as before. sim.letters stays null until the first letter command applies (zero per-tick cost).
##
## THIS FILE'S DATA SHAPE AND READ API ARE BINDING for the net / ui / art lanes (handoffs/letters.md).
## The sim lane owns everything below "--- sim side ---" and may add to it; it must not rename the fields
## or the read functions.
##
## letters: Array (id order) of {id, from, to, text, res (resource index, -1 none), n (units sent),
##   got (units the recipient kept, -1 until delivered), sent (tick), state ("road" | "delivered" | "lost"),
##   at (arrival or lost tick, -1 while on the road), read (bool)} + deal (civs-b1: the deal's id, only on its letters)
## couriers: Array (id order) of {id (= letter id), pid (sender), to, letter (id), leg (0 out, 1 home),
##   path (PackedInt32Array of Defs.tkey tile keys IN WALKING ORDER for the current leg; leg 1 holds the
##   reversed route, or the reversed prefix when the courier was stopped), t0 (tick the leg started),
##   res, n (goods carried now), lost (bool: letter and goods lost, walking home empty-handed)}
## marks_list: Array of {to, from, x, y}: the first delivered letter from a colony to a player places a map
##   marker at the sender's home tile (x, y) for that recipient.
##
## v0.2.3 letters by vessel (lane F, plan 2.6): the "letter" command may carry an optional "mode" (DT.M_FOOT 0,
## M_BARGE 1, M_SHIP 2, M_PLANE 3; absent = foot) and, for barge / ship, "pts" (the client-planned water polyline,
## [[x, y], ...], sender's berth first, recipient's berth last). A vessel letter's letter record and courier record
## get "mode" (and the courier "fp" / "tp", the two port ids); a foot letter has none of these keys, so it saves and
## hashes exactly as before. A vessel courier's path is the polyline's waypoints as tile keys (CourierRoute.pts_keys)
## and its step times come from DT.LETTER_TPT (CourierRoute.vessel_cum); soldiers cannot stop it. The recipient needs
## a port of the same kind, else the letter goes on foot by the command's "route" (the sender is told why).

const Defs = preload("res://sim/defs.gd")   # (not an autoload: every sim file preloads it)

const MAX_TEXT := 280
const MAX_OUT := 3          # couriers on the road (either leg) per player
const KEEP := 50            # letters kept per player (sent + received); older ones are dropped
const GIFT_CAP := 20        # units of one GIFTABLE resource per courier
const STEP_T := 16          # ticks per straight path step (16 SUB/tick at SUB 256 = 1.875 tiles/s at 30 tps)
const STEP_TD := 23         # ticks per diagonal path step (16 * sqrt 2, rounded)
const STEP_W := STEP_T * 100 / Defs.SWIM_SPEED_PCT     # 40: a straight step onto a water tile (swimming)
const STEP_WD := STEP_TD * 100 / Defs.SWIM_SPEED_PCT   # 57: a diagonal step onto a water tile
const NEWS_CAP := 32

var letters: Array = []
var couriers: Array = []
var marks_list: Array = []
var next_due := 0           # tick of the next event any courier has (arrival, home, PvP check); sim gate
## View-only (never saved or hashed): bumps on any change the UI should redraw for.
var version := 0
## View-only queue, Session drains it for the bottom-left lines (cap NEWS_CAP, oldest dropped):
## {kind: "sent"|"arrived"|"home"|"lost"|"stopped", from, to, letter, res, n, kept}
var news: Array = []

var _cum := {}              # courier id -> PackedInt32Array cumulative ticks per path index (derived, not saved)
static var _rx_tag: RegEx = null

# --- read API (view, net, helper) ---------------------------------------------------------

## Letters delivered to pid: unread first, then newest first.
func inbox(pid: int) -> Array:
	var unread_l: Array = []
	var read_l: Array = []
	for i in range(letters.size() - 1, -1, -1):
		var l: Dictionary = letters[i]
		if int(l.to) != pid or String(l.state) != "delivered":
			continue
		if bool(l.read):
			read_l.append(l)
		else:
			unread_l.append(l)
	return unread_l + read_l

## Letters pid sent (any state), newest first.
func sent(pid: int) -> Array:
	var out: Array = []
	for i in range(letters.size() - 1, -1, -1):
		var l: Dictionary = letters[i]
		if int(l.from) == pid:
			out.append(l)
	return out

func unread(pid: int) -> int:
	var n := 0
	for l in letters:
		if int(l.to) == pid and String(l.state) == "delivered" and not bool(l.read):
			n += 1
	return n

## Couriers pid has out (on either leg).
func out_count(pid: int) -> int:
	var n := 0
	for c in couriers:
		if int(c.pid) == pid:
			n += 1
	return n

## Map markers for pid: Array of {from, x, y} (sender's home tile at the first delivered letter).
func marks(pid: int) -> Array:
	var out: Array = []
	for m in marks_list:
		if int(m.to) == pid:
			out.append({"from": int(m.from), "x": int(m.x), "y": int(m.y)})
	return out

## The letter with this id, or {}.
func letter(id: int) -> Dictionary:
	for l in letters:
		if int(l.id) == id:
			return l
	return {}

## Letters the given player may see (to or from them). The AI helper snapshot and any other per-player view
## must use this, never the raw list (privacy rule: every peer holds every letter, only these two may read it).
func visible_to(pid: int) -> Array:
	var out: Array = []
	for l in letters:
		if int(l.to) == pid or int(l.from) == pid:
			out.append(l)
	return out

## Interpolated courier position for drawing: [Vector2 in tiles (tile centre = +0.5, x wrapped), face (1 or -1)].
## tf is a fractional tick (sim.tick + render alpha).
func courier_pos(c: Dictionary, tf: float) -> Array:
	var keys: PackedInt32Array = c.path
	if keys.is_empty():
		return [Vector2.ZERO, 1]
	var cum := cum_of(c)
	var dt := tf - float(c.t0)
	var last := keys.size() - 1
	if dt <= 0.0 or last == 0:
		var t := Defs.key_tile(keys[0])
		return [Vector2(float(t.x) + 0.5, float(t.y) + 0.5), _face(keys, 0)]
	if dt >= float(cum[last]):
		var t := Defs.key_tile(keys[last])
		return [Vector2(float(t.x) + 0.5, float(t.y) + 0.5), _face(keys, last - 1)]
	var i := _seg(cum, int(dt))
	var span := float(cum[i + 1] - cum[i])
	var fr := clampf((dt - float(cum[i])) / maxf(1.0, span), 0.0, 1.0)
	var a := Defs.key_tile(keys[i])
	var b := Defs.key_tile(keys[i + 1])
	var dx := float(Defs.wrap_dx(b.x, a.x))
	var p := Vector2(float(a.x) + dx * fr + 0.5, lerpf(float(a.y), float(b.y), fr) + 0.5)
	p.x = fposmod(p.x, float(Defs.WORLD_W))
	return [p, _face(keys, i)]

## The tile a courier stands on at an integer tick (sim side: PvP checks, stopping). Deterministic.
func tile_at(c: Dictionary, tick: int) -> Vector2i:
	var keys: PackedInt32Array = c.path
	if keys.is_empty():
		return Vector2i.ZERO
	var cum := cum_of(c)
	var dt := tick - int(c.t0)
	if dt <= 0:
		return Defs.key_tile(keys[0])
	var last := keys.size() - 1
	if dt >= cum[last]:
		return Defs.key_tile(keys[last])
	var i := _seg(cum, dt)
	# The courier counts as on tile i until it is past the half-way point of the step.
	if (dt - cum[i]) * 2 >= cum[i + 1] - cum[i]:
		return Defs.key_tile(keys[i + 1])
	return Defs.key_tile(keys[i])

## Tick the courier reaches the end of its current leg's path.
func leg_end(c: Dictionary) -> int:
	var keys: PackedInt32Array = c.path
	if keys.size() < 2:
		return int(c.t0)
	var cum := cum_of(c)
	return int(c.t0) + cum[keys.size() - 1]

## Cumulative ticks per path index (cum[0] = 0), cached per courier id; call forget(c) when a path changes.
func cum_of(c: Dictionary) -> PackedInt32Array:
	var id := int(c.id)
	var hit = _cum.get(id)
	if hit != null and (hit as PackedInt32Array).size() == (c.path as PackedInt32Array).size():
		return hit
	var keys: PackedInt32Array = c.path
	var md := int(c.get("mode", 0))
	if md != 0:   # v0.2.3 vessel courier: waypoint keys, leg length x the mode's ticks per tile
		var vc := CourierRoute.vessel_cum(keys, int(DT.LETTER_TPT.get(md, 10)))
		_cum[id] = vc
		return vc
	var wet: PackedByteArray = c.get("wet", PackedByteArray())
	var cum := PackedInt32Array()
	cum.resize(keys.size())
	var t := 0
	for i in keys.size():
		if i > 0:
			var a := Defs.key_tile(keys[i - 1])
			var b := Defs.key_tile(keys[i])
			var diag := Defs.wrap_dx(b.x, a.x) != 0 and b.y != a.y
			if wet.size() > i and wet[i] == 1:
				t += STEP_WD if diag else STEP_W
			else:
				t += STEP_TD if diag else STEP_T
		cum[i] = t
	_cum[id] = cum
	return cum

func forget(c: Dictionary) -> void:
	_cum.erase(int(c.id))

## Plain text only: control characters become spaces, markup tags ([b], [url=...], [/color]) are removed,
## stray brackets become parentheses, whitespace runs collapse, edges are trimmed, max MAX_TEXT characters.
## Pure and deterministic (PCRE2), used by the UI before sending and by the sim when applying.
static func clean(text: String) -> String:
	if _rx_tag == null:
		_rx_tag = RegEx.new()
		_rx_tag.compile("\\[/?[A-Za-z][^\\[\\]]{0,64}\\]")
	var s := ""
	for i in text.length():
		var ch := text.unicode_at(i)
		if ch < 32 or (ch >= 127 and ch < 160) or ch == 0x2028 or ch == 0x2029:
			s += " "
		else:
			s += String.chr(ch)
	s = _rx_tag.sub(s, "", true)
	s = s.replace("[", "(").replace("]", ")")
	while s.contains("  "):
		s = s.replace("  ", " ")
	s = s.strip_edges()
	if s.length() > MAX_TEXT:
		s = s.substr(0, MAX_TEXT).strip_edges()
	return s

static func _seg(cum: PackedInt32Array, dt: int) -> int:
	# Last index i with cum[i] <= dt (binary search; cum is non-decreasing, cum[0] = 0).
	var lo := 0
	var hi := cum.size() - 1
	while lo < hi:
		var mid := (lo + hi + 1) >> 1
		if cum[mid] <= dt:
			lo = mid
		else:
			hi = mid - 1
	return mini(lo, cum.size() - 2)

static func _face(keys: PackedInt32Array, i: int) -> int:
	if keys.size() < 2:
		return 1
	i = clampi(i, 0, keys.size() - 2)
	var dx := Defs.wrap_dx(Defs.key_tile(keys[i + 1]).x, Defs.key_tile(keys[i]).x)
	if dx == 0:
		dx = Defs.wrap_dx(Defs.key_tile(keys[keys.size() - 1]).x, Defs.key_tile(keys[0]).x)
	return 1 if dx >= 0 else -1

# --- sim side (letters-sim lane) -----------------------------------------------------------
# apply_letter(sim, p, cmd), apply_read(sim, p, cmd), step(sim), on_restart(sim, pid), has_state(), canonical() -> Array,
# to_dict() -> Dictionary, from_dict(sim, d) -> void. See handoffs/letters.md.
#
# Each courier record also holds "agent": the colonist's own dictionary while it is away (out of colony.agents, but
# still in colony.population() through colony.couriers, its household and its family). Every rule here is integer
# and ordered (letters and couriers in id order, army rows in row order), so peers agree tick for tick.

const CourierRoute = preload("res://sim/courier_route.gd")
const AD = preload("res://sim/army/army_defs.gd")
const CA = preload("res://sim/colony_army.gd")
const Families = preload("res://sim/families.gd")
const Commands = preload("res://sim/commands.gd")
const DT = preload("res://sim/transport/defs_transport.gd")
const Lines = preload("res://sim/transport/lines.gd")
const AirRoute = preload("res://sim/transport/air_route.gd")
const Cargo = preload("res://sim/transport/cargo.gd")

const PVP_EVERY := 15                     # ticks between PvP checks while a courier is on its way out
const PVP_REACH := Defs.SUB * 3 / 2       # 1.5 tiles (SUB, Euclidean)
const FAR := 1 << 50                      # next_due with nothing due (exact as a JSON double)
const HASH_P := 2147483647

var next_id := 1                          # next letter (= courier) id

## Lane letters (Sim._run "letter"): p writes to cmd.to. Every refusal is one event to p and changes nothing.
func apply_letter(sim, p: int, cmd: Dictionary) -> void:
	var to := int(cmd.get("to", -1))
	var rp = sim.player(to)
	if to == p:
		sim.event("You can't send a letter to yourself.", p)
		return
	if rp == null or rp.colony == null:
		sim.event("There is no such player to write to.", p)
		return
	if bool(rp.defeated):
		sim.event("%s's colony has fallen; no courier can reach it." % _name(rp), p)
		return
	# v0.2.3 mode (absent = foot: nothing below changes for a foot letter, texts included). A vessel letter is checked
	# by the transport (stateless: ports of the mode at both ends, gift cap, the route); a recipient with no port of
	# that kind sends it on foot instead, and every later refusal says so first (`pre`).
	var mode := _cmd_mode(cmd)
	if mode < 0:
		sim.event("That isn't a way to send a letter.", p)
		return
	var pre := ""
	var tr = null
	var vr := {}
	if mode != DT.M_FOOT:
		tr = sim.get("transport")
		if tr == null:
			sim.event(no_port_text(mode), p)
			return
		vr = tr.apply_ship_letter(sim, p, {"to": to, "mode": mode, "n": int(cmd.get("n", 0)), "pts": cmd.get("pts", [])})
		var rc := int(vr.get("reason", Lines.R_MODE))
		if rc == Lines.R_THEIR_PORT:
			pre = their_port_text(_name(rp), mode)
			mode = DT.M_FOOT
		elif rc == Lines.R_NO_PORT or rc == Lines.R_MODE:
			sim.event(no_port_text(mode), p)
			return
		elif rc != Lines.R_OK and rc != Lines.R_GIFT:   # R_GIFT: the cap check below says it in letter words
			sim.event(route_text(rc, mode), p)
			return
	var sp_ := pre + " " if pre != "" else ""
	var text := clean(String(cmd.get("text", "")))
	var rs := String(cmd.get("res", ""))
	var n := int(cmd.get("n", 0))
	var r := -1
	if rs != "" or n != 0:
		if not Commands.GIFTABLE.has(rs):
			sim.event(sp_ + not_gift_text(), p)
			return
		var cap := gift_cap(mode)
		if n < 0 or n > cap:
			if mode == DT.M_FOOT:
				sim.event(sp_ + cap_text(mode), p)
			else:
				sim.event(cap_text(mode), p)
			return
		if n > 0:
			r = Defs.res_index(rs)
	if text == "" and r < 0:   # a gift (GIFTABLE res, n > 0) may travel without words; nothing at all may not
		sim.event(sp_ + empty_text(), p)
		return
	if mode == DT.M_PLANE and r >= 0 and not DT.is_light(r):
		sim.event(light_text(), p)
		return
	var sp = sim.players[p]
	var col = sp.colony
	if r >= 0:
		var free := gift_free(col, r)
		if free < n:
			sim.event(sp_ + stock_text(rs, n, free), p)
			return
	else:
		n = 0
	if out_count(p) >= MAX_OUT:
		sim.event(sp_ + couriers_text(), p)
		return
	if col.agents.size() <= 1:
		sim.event(sp_ + colonists_text(), p)
		return
	var a = _pick(col)
	if a == null:
		sim.event(sp_ + no_free_text(), p)
		return
	var route := PackedInt32Array()
	var wet := PackedByteArray()
	if mode == DT.M_FOOT:
		# The route comes planned in the command (CourierRoute.encode, home to home); the sim only checks its geometry
		# and never reads the world for it. decode gives the walking-order keys, keys[0] = col.home.
		var rt := String(cmd.get("route", ""))
		if rt != "" and CourierRoute.check(col.home, rt, rp.colony.home):
			route = CourierRoute.decode(col.home, rt)
		if route.size() < 2:
			sim.event(sp_ + no_land_text(_name(rp)), p)
			return
		# Swim tiles (v0.21): read from the world's terrain without generating chunks (World.terrain_peek), so every
		# peer gets the same flags. A water run longer than SWIM_RUN refuses the letter (the map changed since it was
		# planned). Empty when the route is all land (old hashes and saves unchanged).
		wet = CourierRoute.wet_of(sim.world, route)
		if CourierRoute.max_run(wet) > CourierRoute.SWIM_RUN:
			sim.event(sp_ + "Too much open water between you and %s." % _name(rp), p)
			return
		if wet.count(1) == 0:
			wet = PackedByteArray()
	else:
		# The polyline the transport just validated (planes: berth to berth, straight), as waypoint keys.
		var vpts := _vessel_pts(tr, mode, vr, cmd.get("pts", []))
		route = CourierRoute.pts_keys(vpts)
		if route.size() < 2:
			sim.event(Lines.reason_text(Lines.R_TAMPERED) + ".", p)
			return
		# v0.2.3 (Owen 12-13): a plane letter burns fuel, the cargo-plane rule (plane_fuel), paid ONCE here from the
		# sender's free stock (Cargo.pay, as a cargo plane pays at takeoff). The last refusal: nothing has left yet.
		if mode == DT.M_PLANE:
			var fuel := plane_fuel(vpts)
			var have := fuel_have(col)
			if have < fuel or not Cargo.pay(sim, p, [[Defs.Res.FUEL, fuel]], 1):
				sim.event(fuel_text(fuel, have), p)
				return
			tr.burned += fuel   # v023-simfix: one fuel book for every plane (stock + buffers + holds + lost + burned)
	dispatch(sim, p, to, text, r, n, mode, route, wet, vr, a, pre)

## Departure of a courier everything was checked for (apply_letter; sim/deals.gd for an offer or a deal's goods, which
## pass the deal's id): the colonist leaves colony.agents (as a recruit does), the goods leave storage. Returns the
## letter's id.
func dispatch(sim, p: int, to: int, text: String, r: int, n: int, mode: int, route: PackedInt32Array, wet: PackedByteArray,
		vr: Dictionary, a: Dictionary, pre := "", deal := 0) -> int:
	var col = sim.player(p).colony
	if int(a.b) != 0 or not (a.get("task", {}) as Dictionary).is_empty():
		col._release(a)
		if int(a.b) != 0:
			var wb = col.building(int(a.b))
			if wb != null:
				wb.workers -= 1
			a.b = 0
		a.task = {}
	if not (a.get("path", []) as Array).is_empty():
		a.path = []
	a.inside = false
	col.agents.erase(a)
	col.couriers += 1
	var got := 0
	if r >= 0:
		got = col.hand_out(r, n)
	var now: int = sim.tick
	var id := next_id
	next_id += 1
	var lr := {"id": id, "from": p, "to": to, "text": text, "res": r, "n": got, "got": -1, "sent": now,
		"state": "road", "at": -1, "read": false}
	var cr := {"id": id, "pid": p, "to": to, "letter": id, "leg": 0, "path": route, "t0": now, "res": r,
		"n": got, "lost": false, "agent": a, "wet": wet}
	if mode != DT.M_FOOT:   # optional keys: a foot letter keeps the old shape (saves and hashes as before)
		lr["mode"] = mode
		cr["mode"] = mode
		cr["fp"] = int(vr.get("from_port", 0))
		cr["tp"] = int(vr.get("to_port", 0))
	if deal != 0:           # civs-b1, optional key: a letter without a deal saves and hashes as before
		lr["deal"] = deal
	letters.append(lr)
	couriers.append(cr)
	if pre != "":
		sim.event(pre, p)
	var ne := _news("sent", p, to, id, r, got, -1)
	if mode != DT.M_FOOT:
		ne["mode"] = mode
	_trim(p)
	_trim(to)
	_reschedule(now)
	return id

## Lane letters (Sim._run "letter_read"): p marks delivered letters addressed to p as read.
func apply_read(_sim, p: int, cmd: Dictionary) -> void:
	var ids = cmd.get("ids", [])
	if typeof(ids) != TYPE_ARRAY and typeof(ids) != TYPE_PACKED_INT32_ARRAY and typeof(ids) != TYPE_PACKED_INT64_ARRAY:
		return
	var want := {}
	for v in ids:
		want[int(v)] = true
	var hit := false
	for l in letters:
		if want.has(int(l.id)) and int(l.to) == p and String(l.state) == "delivered" and not bool(l.read):
			l.read = true
			hit = true
	if hit:
		version += 1

## The sim's gate: `if letters != null and tick >= letters.next_due: letters.step(self)` (acting player 0).
func step(sim) -> void:
	var now: int = sim.tick
	if now % PVP_EVERY == 0:
		_pvp_pass(sim, now)
	var i := 0
	while i < couriers.size():
		var c: Dictionary = couriers[i]
		if int(c.leg) == 0 and now >= leg_end(c):
			_arrive(sim, c, now)
		if int(c.leg) == 1 and now >= leg_end(c):
			_home(sim, c)
			couriers.remove_at(i)
			forget(c)
			continue
		i += 1
	_reschedule(now)

## A restart of pid (relations H11, Sim._rel_restart, where the old colony's soldiers go): the old colony's couriers
## are gone with it, their letters still on the road are lost. Couriers walking TO pid carry on (they deliver into
## pid's colony of the day).
func on_restart(sim, pid: int) -> void:
	var now: int = sim.tick
	var hit := false
	var i := 0
	while i < couriers.size():
		var c: Dictionary = couriers[i]
		if int(c.pid) != pid:
			i += 1
			continue
		var l := letter(int(c.letter))
		if not l.is_empty() and String(l.state) == "road":
			l.state = "lost"
			l.at = now
			_news("lost", pid, int(c.to), int(c.letter), int(c.res), int(c.n), 0)
			_deal_news(sim, l, now)
		couriers.remove_at(i)
		forget(c)
		hit = true
	if hit:
		_trim(pid)
		_reschedule(now)

func has_state() -> bool:
	return not letters.is_empty() or not couriers.is_empty() or not marks_list.is_empty()

## Hashed state (ints only; text and the colonist dict by a stable codepoint hash, never String.hash()).
func canonical() -> Array:
	var a: Array = [next_id, next_due, letters.size(), couriers.size(), marks_list.size()]
	for l in letters:
		a.append_array([int(l.id), int(l.from), int(l.to), _shash(String(l.text)), int(l.res), int(l.n), int(l.got),
			int(l.sent), _state_code(String(l.state)), int(l.at), 1 if bool(l.read) else 0])
		if int(l.get("mode", 0)) != 0:   # v0.2.3 vessel letter (foot letters hash as before)
			a.append_array([-1, int(l.mode)])
		if int(l.get("deal", 0)) != 0:   # civs-b1: a deal's letter
			a.append_array([-2, int(l.deal)])
	for c in couriers:
		var keys: PackedInt32Array = c.path
		var ag: Dictionary = c.agent
		a.append_array([int(c.id), int(c.pid), int(c.to), int(c.letter), int(c.leg), keys.size(),
			keys[0] if keys.size() > 0 else -1, keys[keys.size() - 1] if keys.size() > 0 else -1, _phash(keys),
			int(c.t0), int(c.res), int(c.n), 1 if bool(c.lost) else 0,
			int(ag.get("id", -1)), _shash(JSON.stringify(ag, "", true))])
		var wet: PackedByteArray = c.get("wet", PackedByteArray())
		if not wet.is_empty():
			a.append(_whash(wet))
		if int(c.get("mode", 0)) != 0:   # v0.2.3 vessel courier (foot couriers hash as before)
			a.append_array([-1, int(c.mode), int(c.get("fp", 0)), int(c.get("tp", 0))])
	for m in marks_list:
		a.append_array([int(m.to), int(m.from), int(m.x), int(m.y)])
	return a

func to_dict() -> Dictionary:
	var cl: Array = []
	for c in couriers:
		var pa: Array = []
		for k in (c.path as PackedInt32Array):
			pa.append(k)
		var cd := {"id": c.id, "pid": c.pid, "to": c.to, "letter": c.letter, "leg": c.leg, "path": pa, "t0": c.t0,
			"res": c.res, "n": c.n, "lost": c.lost, "agent": (c.agent as Dictionary).duplicate(true)}
		var wet: PackedByteArray = c.get("wet", PackedByteArray())
		if not wet.is_empty():
			var wa: Array = []
			for w in wet:
				wa.append(w)
			cd["wet"] = wa
		if int(c.get("mode", 0)) != 0:   # v0.2.3 vessel courier: optional keys (foot couriers save as before)
			cd["mode"] = int(c.mode)
			cd["fp"] = int(c.get("fp", 0))
			cd["tp"] = int(c.get("tp", 0))
		cl.append(cd)
	var ll: Array = []
	for l in letters:
		ll.append((l as Dictionary).duplicate())
	var ml: Array = []
	for m in marks_list:
		ml.append((m as Dictionary).duplicate())
	return {"letters": ll, "couriers": cl, "marks": ml, "next_id": next_id, "next_due": next_due}

## Load (after every player's colony): ints back from JSON doubles, the derived caches and colony.couriers rebuilt.
func from_dict(sim, d: Dictionary) -> void:
	letters.clear()
	couriers.clear()
	marks_list.clear()
	_cum.clear()
	news.clear()
	for e in d.get("letters", []):
		var le := {"id": int(e.id), "from": int(e.from), "to": int(e.to), "text": String(e.text),
			"res": int(e.res), "n": int(e.n), "got": int(e.got), "sent": int(e.sent), "state": String(e.state),
			"at": int(e.at), "read": bool(e.read)}
		if int(e.get("mode", 0)) != 0:
			le["mode"] = int(e.mode)
		if int(e.get("deal", 0)) != 0:
			le["deal"] = int(e.deal)
		letters.append(le)
	for e in d.get("couriers", []):
		var keys := PackedInt32Array()
		for k in e.get("path", []):
			keys.append(int(k))
		var wet := PackedByteArray()
		for w in e.get("wet", []):
			wet.append(int(w))
		var ce := {"id": int(e.id), "pid": int(e.pid), "to": int(e.to), "letter": int(e.letter),
			"leg": int(e.leg), "path": keys, "t0": int(e.t0), "res": int(e.res), "n": int(e.n), "lost": bool(e.lost),
			"agent": CA._ints(e.get("agent", {})), "wet": wet}
		if int(e.get("mode", 0)) != 0:
			ce["mode"] = int(e.mode)
			ce["fp"] = int(e.get("fp", 0))
			ce["tp"] = int(e.get("tp", 0))
		couriers.append(ce)
	for e in d.get("marks", []):
		marks_list.append({"to": int(e.to), "from": int(e.from), "x": int(e.x), "y": int(e.y)})
	next_id = int(d.get("next_id", 1))
	next_due = int(d.get("next_due", FAR))
	recount(sim)
	version += 1

## colony.couriers (derived) = this player's couriers on the road.
func recount(sim) -> void:
	for pl in sim.players:
		if pl.colony != null:
			pl.colony.couriers = 0
	for c in couriers:
		var pl = sim.player(int(c.pid))
		if pl != null and pl.colony != null:
			pl.colony.couriers += 1

# --- internals ------------------------------------------------------------------------------

## The colonist who carries the letter: recruit order (idle first, then busy), able to work, up, empty-handed.
static func _pick(col):
	for pass_ in 2:
		for a in col.agents:
			if (int(a.b) == 0) != (pass_ == 0):
				continue
			if not Families.can_work(a) or bool(a.get("down", false)) or int(a.get("carry", -1)) >= 0:
				continue
			return a
	return null

## End of leg 0: deliver into the recipient's colony of the day (up to room_for; the rest rides home), turn round.
func _arrive(sim, c: Dictionary, now: int) -> void:
	var l := letter(int(c.letter))
	var to := int(c.to)
	var from := int(c.pid)
	var got := 0
	var line := ""
	var rp = sim.player(to)
	if not bool(c.lost) and int(c.res) >= 0 and int(c.n) > 0 and rp != null and rp.colony != null:
		got = rp.colony.deposit_goods(int(c.res), int(c.n))
		c.n = int(c.n) - got
	if not l.is_empty() and String(l.state) == "road":
		l.state = "delivered"
		l.at = now
		l.got = got
		line = _deal_news(sim, l, now)
	var sp = sim.player(from)
	if sp != null and sp.colony != null and _mark_at(to, from) < 0:
		marks_list.append({"to": to, "from": from, "x": int(sp.colony.home.x), "y": int(sp.colony.home.y)})
	var ne := _news("arrived", from, to, int(c.letter), int(c.res), int(l.get("n", 0)) if not l.is_empty() else 0, got)
	_mode_news(sim, ne, c, int(c.get("tp", 0)))
	if line != "":
		ne["line"] = line
	var keys: PackedInt32Array = c.path
	var back := PackedInt32Array()
	back.resize(keys.size())
	for k in keys.size():
		back[k] = keys[keys.size() - 1 - k]
	c.path = back
	var wet: PackedByteArray = c.get("wet", PackedByteArray())
	if not wet.is_empty():
		wet = wet.duplicate()
		wet.reverse()
		c.wet = wet
	c.leg = 1
	c.t0 = now
	forget(c)
	_trim(from)
	_trim(to)

## End of leg 1: the colonist is back in colony.agents (id order) at the path's last tile, leftover goods stored.
func _home(sim, c: Dictionary) -> void:
	var from := int(c.pid)
	var sp = sim.player(from)
	if sp == null or sp.colony == null:
		return
	var col = sp.colony
	var a: Dictionary = c.agent
	var keys: PackedInt32Array = c.path
	var t: Vector2i = Defs.key_tile(keys[keys.size() - 1]) if keys.size() > 0 else col.home
	if int(c.get("mode", 0)) != 0:   # v0.2.3: a vessel courier steps off at its port and is home (path ends on a berth)
		t = col.home
	var x: int = t.x * Defs.SUB + Defs.SUB / 2
	var y: int = t.y * Defs.SUB + Defs.SUB / 2
	a.x = x; a.y = y; a.px = x; a.py = y
	a.b = 0
	a.task = {}
	a.path = []
	CA._insert_agent(col, a)
	col.couriers = maxi(0, int(col.couriers) - 1)
	var back := 0
	if not bool(c.lost) and int(c.res) >= 0 and int(c.n) > 0:
		back = col.deposit_goods(int(c.res), int(c.n))
	c.n = 0
	var ne := _news("home", from, int(c.to), int(c.letter), int(c.res), back, -1)
	_mode_news(sim, ne, c, int(c.get("fp", 0)))

## Every PVP_EVERY ticks with PvP on: the first live soldier (row order) of a player that can damage the sender,
## within PVP_REACH of the tile an outgoing courier stands on, stops it. Hard (may_kill): the colonist dies.
## Chill: knocked out, the letter and goods are lost and it walks home the way it came.
func _pvp_pass(sim, now: int) -> void:
	var rel = sim.relations
	var army = sim.army
	if rel == null or army == null or int(army.live) == 0 or not rel.pvp_on():
		return
	var i := 0
	while i < couriers.size():
		var c: Dictionary = couriers[i]
		if int(c.leg) != 0 or bool(c.lost) or int(c.get("mode", 0)) != 0:   # v0.2.3: aboard a vessel, out of reach
			i += 1
			continue
		var sender := int(c.pid)
		var t := tile_at(c, now)
		var cx := t.x * Defs.SUB + Defs.SUB / 2
		var cy := t.y * Defs.SUB + Defs.SUB / 2
		var by := -1
		var n: int = army.n
		for u in n:
			var st: int = army.state[u]
			if st != AD.St.IDLE and st != AD.St.MOVE and st != AD.St.FIGHT:
				continue
			var o := AD.faction_pid(int(army.faction[u]))
			if o < 0 or o == sender:
				continue
			var dy: int = int(army.y[u]) - cy
			if dy > PVP_REACH or dy < -PVP_REACH:
				continue
			var dx := Defs.wrap_delta_sub(int(army.x[u]), cx)
			if dx * dx + dy * dy > PVP_REACH * PVP_REACH:
				continue
			if not rel.can_damage(o, sender, now):
				continue
			by = o
			break
		if by < 0:
			i += 1
			continue
		if _stop(sim, c, now, by, bool(rel.may_kill(by, sender))):
			couriers.remove_at(i)
			forget(c)
			continue
		i += 1

## Returns true when the courier is gone (Hard: dead).
func _stop(sim, c: Dictionary, now: int, by: int, kill: bool) -> bool:
	var from := int(c.pid)
	var to := int(c.to)
	var l := letter(int(c.letter))
	if not l.is_empty() and String(l.state) == "road":
		l.state = "lost"
		l.at = now
		_deal_news(sim, l, now)
	var n0 := int(c.n)
	_news("lost", from, to, int(c.letter), int(c.res), n0, 0)
	var ne := _news("stopped", from, to, int(c.letter), int(c.res), n0, 0)
	ne["by"] = by
	var sp = sim.player(from)
	if kill:
		if sp != null and sp.colony != null:
			var col = sp.colony
			col.couriers = maxi(0, int(col.couriers) - 1)
			var a: Dictionary = c.agent
			col.note_death(a, "battle")
			if col.cit_host != null:
				col.cit_host.removed(a)          # the household loses a member (as colony._kill / on_unit_dead)
			if col.families != null:
				col.families.on_death(col, a, "battle")
		_trim(from)
		return true
	# Chill: walk home from the tile it stood on, back along the path it came.
	var keys: PackedInt32Array = c.path
	var idx := 0                          # the tile it stands on (tile_at's half-step rule)
	var cum := cum_of(c)
	var dt := now - int(c.t0)
	if dt > 0 and keys.size() > 1:
		idx = _seg(cum, dt)
		if dt >= cum[keys.size() - 1]:
			idx = keys.size() - 1
		elif (dt - cum[idx]) * 2 >= cum[idx + 1] - cum[idx]:
			idx += 1
	var back := PackedInt32Array()
	back.resize(idx + 1)
	for k in idx + 1:
		back[k] = keys[idx - k]
	c.path = back
	var wet: PackedByteArray = c.get("wet", PackedByteArray())
	if not wet.is_empty():
		var wb := wet.slice(0, idx + 1)
		wb.reverse()
		c.wet = wb if wb.count(1) > 0 else PackedByteArray()
	c.leg = 1
	c.t0 = now
	c.lost = true
	c.n = 0
	forget(c)
	_trim(from)
	return false

## Keep the newest KEEP letters pid is part of (sent or received); never drop one on the road.
func _trim(pid: int) -> void:
	var cnt := 0
	for l in letters:
		if int(l.from) == pid or int(l.to) == pid:
			cnt += 1
	if cnt <= KEEP:
		return
	var i := 0
	while cnt > KEEP and i < letters.size():
		var l: Dictionary = letters[i]
		if (int(l.from) == pid or int(l.to) == pid) and String(l.state) != "road":
			letters.remove_at(i)
			cnt -= 1
			continue
		i += 1

func _reschedule(now: int) -> void:
	var nd := FAR
	var out := false
	for c in couriers:
		nd = mini(nd, leg_end(c))
		if int(c.leg) == 0 and not bool(c.lost) and int(c.get("mode", 0)) == 0:
			out = true
	if out:
		nd = mini(nd, (now / PVP_EVERY + 1) * PVP_EVERY)
	next_due = maxi(nd, now + 1) if nd != FAR else FAR
	version += 1

## civs-b1: a deal's letter arrived or was lost (sim/deals.gd). The recipient's line for an offer, else "".
func _deal_news(sim, l: Dictionary, now: int) -> String:
	if int(l.get("deal", 0)) == 0 or sim.deals == null:
		return ""
	return sim.deals.on_letter(sim, l, now)

func _mark_at(to: int, from: int) -> int:
	for i in marks_list.size():
		var m: Dictionary = marks_list[i]
		if int(m.to) == to and int(m.from) == from:
			return i
	return -1

func _news(kind: String, from: int, to: int, id: int, res: int, n: int, kept: int) -> Dictionary:
	var e := {"kind": kind, "from": from, "to": to, "letter": id, "res": res, "n": n, "kept": kept}
	news.append(e)
	while news.size() > NEWS_CAP:
		news.pop_front()
	version += 1
	return e

static func _name(p) -> String:
	return String(p.name) if String(p.name) != "" else "another player"

# --- v0.2.3 letters by vessel (lane F) ----------------------------------------------------------------------------

## v0.2.3 (Owen 12-13): fuel a plane letter burns for its flight `pts` (the berth-to-berth polyline, AirRoute.route):
## the cargo-plane rule, 1 per DT.FUEL_TILES (40) tiles of wrapped Chebyshev length, rounded up, at least 1. Pure; the
## letter dialog shows it. Taken once, at send, from the sender's stock (the flight home is free).
static func plane_fuel(pts: Array) -> int:
	var tiles := 0
	for i in range(1, pts.size()):
		tiles += AirRoute.length(pts[i - 1], pts[i])
	return AirRoute.fuel_for(tiles)

## v0.2.3 lane j2: fuel a letter by `mode` burns for its polyline `pts`: plane_fuel for a plane, 0 otherwise (boats
## burn fuel from the freight round on: one change here).
static func fuel_for(mode: int, pts: Array) -> int:
	return plane_fuel(pts) if mode == DT.M_PLANE else 0

## Fuel the colony can spend on a plane letter now (free stock, and with citizens only the public share).
static func fuel_have(col) -> int:
	if col == null:
		return 0
	var have := Cargo.stock_free(col, Defs.Res.FUEL)
	if col.cit != null:
		have = mini(have, int(col.cit.public_stock(Defs.Res.FUEL)))
	return have

## Units of resource index r the colony may give away now (unreserved stock, with citizens only the public share).
static func gift_free(col, r: int) -> int:
	var free := maxi(0, int(col.stock[r]) - int(col.stock_reserved[r]))
	if col.cit != null:
		free = mini(free, int(col.cit.public_stock(r)))
	return free

## Is a colonist free to carry a letter (the one apply_letter would pick)?
static func can_pick(col) -> bool:
	return col != null and _pick(col) != null

## The name apply_letter uses for a player ("another player" when blank).
static func who(p) -> String:
	return _name(p) if p != null else "another player"

## who() at the start of a sentence: only the words for a blank name get a capital, a real name stays as typed.
static func who_start(name: String) -> String:
	return "Another player" if name == "another player" else name

# The refusal texts apply_letter posts, as pure helpers so the write dialog shows the very same words before Send
# (lane v023-j2; one source, the strings unchanged).
static func no_port_text(mode: int) -> String:
	return "You have no %s to send a %s from." % [_port_word(mode), _mode_word(mode)]

static func their_port_text(name: String, mode: int) -> String:
	return "%s has no %s, so the letter goes on foot." % [who_start(name), _port_word(mode)]

static func route_text(rc: int, mode: int) -> String:
	return Lines.reason_text(rc, int(DT.MODE_VESSEL.get(mode, 0))) + "."

static func not_gift_text() -> String:
	return "That can't be sent as a gift."

static func cap_text(mode: int) -> String:
	if mode == DT.M_FOOT:
		return "A courier carries at most %d of a gift." % GIFT_CAP
	return "A %s carries at most %d of a gift." % [_mode_word(mode), gift_cap(mode)]

static func empty_text() -> String:
	return "The letter is empty."

static func light_text() -> String:
	return Lines.reason_text(Lines.R_LIGHT, DT.V_CARGO_PLANE) + "."

static func stock_text(rs: String, n: int, free: int) -> String:
	return "Not enough %s to send %d (%d free)." % [rs.replace("_", " "), n, free]

static func couriers_text() -> String:
	return "All %d of your couriers are already on the road." % MAX_OUT

static func colonists_text() -> String:
	return "Your colony needs more than one colonist to spare a courier."

static func no_free_text() -> String:
	return "No colonist is free to carry the letter."

static func no_land_text(name: String) -> String:
	return "No land route to %s's colony." % name

static func fuel_text(need: int, have: int) -> String:
	return "Not enough fuel for the plane: needs %d, have %d." % [need, have]

## A mode in words ("barge", "ship", "plane"; "courier" on foot) and the port it needs ("dock or harbour", ...).
static func mode_word(mode: int) -> String:
	return _mode_word(mode)

static func port_word(mode: int) -> String:
	return _port_word(mode)

## Gift cap of a mode: GIFT_CAP (20) on foot, DT.GIFT_CAP by barge (40), ship (80) or plane (40).
static func gift_cap(mode: int) -> int:
	return GIFT_CAP if mode == DT.M_FOOT else int(DT.GIFT_CAP.get(mode, GIFT_CAP))

## The command's mode: absent = DT.M_FOOT; -1 = not a whole number in M_FOOT..M_PLANE (refused).
static func _cmd_mode(cmd: Dictionary) -> int:
	if not cmd.has("mode"):
		return DT.M_FOOT
	var m = cmd["mode"]
	if typeof(m) != TYPE_INT and typeof(m) != TYPE_FLOAT:
		return -1
	var mi := int(m)
	if float(mi) != float(m) or mi < DT.M_FOOT or mi > DT.M_PLANE:
		return -1
	return mi

static func _mode_word(mode: int) -> String:
	match mode:
		DT.M_BARGE:
			return "barge"
		DT.M_SHIP:
			return "ship"
		DT.M_PLANE:
			return "plane"
	return "courier"

## The port a mode needs at both ends, in words (a barge may use a dock or a harbour).
static func _port_word(mode: int) -> String:
	match mode:
		DT.M_BARGE:
			return "dock or harbour"
		DT.M_SHIP:
			return "harbour"
		DT.M_PLANE:
			return "airport"
	return "port"

## The polyline transport.apply_ship_letter just validated: planes fly berth to berth (AirRoute.route), water
## modes take the command's pts (Vector2i waypoints, or [[x, y], ...] off the wire, as Transport._letter reads them).
static func _vessel_pts(tr, mode: int, vr: Dictionary, raw) -> Array:
	if mode == DT.M_PLANE:
		var a: Dictionary = tr.port(int(vr.get("from_port", 0)))
		var b: Dictionary = tr.port(int(vr.get("to_port", 0)))
		if a.is_empty() or b.is_empty():
			return []
		return AirRoute.route(a.berth, b.berth)
	if typeof(raw) == TYPE_ARRAY and not raw.is_empty() and typeof(raw[0]) == TYPE_VECTOR2I:
		return raw
	return Lines.pts_from_cmd(raw)

## A vessel courier's news entry also gets "mode" and "port" (DT.P_* of the port it reached: the recipient's on
## "arrived", the sender's on "home"; the mode's usual kind when that port is gone) and, on "arrived", "line": the
## recipient's text ("A ship from Owen arrived at the harbour"). Foot news entries are unchanged.
func _mode_news(sim, ne: Dictionary, c: Dictionary, port_id: int) -> void:
	var mode := int(c.get("mode", 0))
	if mode == DT.M_FOOT:
		return
	var kind := int(DT.mode_ports(mode)[0])   # barge: dock, ship: harbour, plane: airport
	var tr = sim.get("transport")
	if tr != null and port_id != 0:
		var pr: Dictionary = tr.port(port_id)
		if not pr.is_empty():
			kind = int(pr.kind)
	ne["mode"] = mode
	ne["port"] = kind
	if String(ne.kind) == "arrived":
		var sp = sim.player(int(c.pid))
		ne["line"] = arrival_text(mode, _name(sp) if sp != null else "another player", kind)

## "A ship from Owen arrived at the harbour" / "A barge from Owen arrived at the dock" / "A plane from Owen landed
## at the airport". `port_kind` = DT.P_* of the port it reached.
static func arrival_text(mode: int, from_name: String, port_kind: int) -> String:
	var where := String(DT.PORT_NAMES.get(port_kind, "port")).to_lower()
	if mode == DT.M_PLANE:
		return "A plane from %s landed at the %s" % [from_name, where]
	return "A %s from %s arrived at the %s" % [_mode_word(mode), from_name, where]

static func _state_code(st: String) -> int:
	match st:
		"road":
			return 0
		"delivered":
			return 1
		"lost":
			return 2
	return 3

## Stable text hash: Unicode codepoints, rolling mod 2^31-1 (the same on every OS and build).
static func _shash(s: String) -> int:
	var h := s.length()
	for i in s.length():
		h = (h * 31 + s.unicode_at(i)) % HASH_P
	return h

static func _whash(wet: PackedByteArray) -> int:
	var h := 7
	for w in wet:
		h = (h * 31 + w) % HASH_P
	return h

static func _phash(keys: PackedInt32Array) -> int:
	var h := 0
	for k in keys:
		h = (h * 31 + k) % HASH_P
	return h
