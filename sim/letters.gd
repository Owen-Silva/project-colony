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
##   at (arrival or lost tick, -1 while on the road), read (bool)}
## couriers: Array (id order) of {id (= letter id), pid (sender), to, letter (id), leg (0 out, 1 home),
##   path (PackedInt32Array of Defs.tkey tile keys IN WALKING ORDER for the current leg; leg 1 holds the
##   reversed route, or the reversed prefix when the courier was stopped), t0 (tick the leg started),
##   res, n (goods carried now), lost (bool: letter and goods lost, walking home empty-handed)}
## marks_list: Array of {to, from, x, y}: the first delivered letter from a colony to a player places a map
##   marker at the sender's home tile (x, y) for that recipient.

const Defs = preload("res://sim/defs.gd")   # (not an autoload: every sim file preloads it)

const MAX_TEXT := 280
const MAX_OUT := 3          # couriers on the road (either leg) per player
const KEEP := 50            # letters kept per player (sent + received); older ones are dropped
const GIFT_CAP := 20        # units of one GIFTABLE resource per courier
const STEP_T := 16          # ticks per straight path step (16 SUB/tick at SUB 256 = 1.875 tiles/s at 30 tps)
const STEP_TD := 23         # ticks per diagonal path step (16 * sqrt 2, rounded)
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
	var cum := PackedInt32Array()
	cum.resize(keys.size())
	var t := 0
	for i in keys.size():
		if i > 0:
			var a := Defs.key_tile(keys[i - 1])
			var b := Defs.key_tile(keys[i])
			var diag := Defs.wrap_dx(b.x, a.x) != 0 and b.y != a.y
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
# apply_letter(sim, p, cmd), apply_read(sim, p, cmd), step(sim), on_restart(sim, pid), canonical() -> Array,
# to_dict() -> Dictionary, from_dict(d) -> void. See handoffs/letters.md.
