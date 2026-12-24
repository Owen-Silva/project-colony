extends RefCounted
## Squad order queues (stage 5, lane A2): move, attack, engage (attack-move), hold, patrol, retreat and guard,
## up to QMAX per squad (shift-queue with "q": true), stances via posts and leashes, formation slots through
## formations.gd and per-player ownership. Integers only, ring buffers (O(1) push/pop, no per-tick allocation),
## squads walked in ascending id order: lockstep-safe. Coordinates in commands are TILES; state is SUB.
##
## HOOKS for wave 1 (army-wire-sim; these files are fenced from this lane):
## - commands.gd: ORDER_OPS (commands_army.gd) += "patrol", "guard"; army_order keys += "q" (bool), "arg" (int:
##   guard radius tiles / hold ticks); validate delegates army_order to OrdersArmy.validate(cmd).
## - sim.gd _apply (~544-589, _own_squads): refuse the WHOLE command with orders.own_ok(army, by, ids) (by =
##   the sender pid, < 0 = world/AI); state_hash appends orders.canonical() and to_dict/from_dict save
##   "army_orders" = orders.to_dict() ONLY when non-empty (a peaceful game hashes and saves exactly as before).
## - army.gd: var orders = OrdersArmy.new(); apply_command "army_order" (~1407-1456) -> return
##   orders.apply_order(self, cmd, int(cmd.get("by", 0))); tick() after `now` is set -> orders.tick(self, now);
##   _order_goal (~682-699) -> var g: Vector2i = orders.slot_goal(self, sq, u); gx[u] = g.x; gy[u] = g.y;
##   _pick/_target_ok -> skip a target v when not orders.leash_ok(self, sq, x[v], y[v]); GUARD acquisition
##   radius >= post_r for AGGRESSIVE squads (_think ~614-680); Op.HOLD idle members walk back to slot_goal;
##   squads.destroy(sq) -> orders.clear(sq); to_dict/from_dict/canonical (~1479-1566) carry the orders when
##   non-empty. squad_second() is a no-op kept for callers of the old hook (army.gd no longer calls it).
## - Fast paths (wire-b7, derived, never saved or hashed): `any_queued` (some order was ever pushed) and `posted` (some
##   post was ever set; army.gd from_dict recomputes it from the loaded squads). tick() returns at once while both
##   are false; army.gd reads `posted` once a tick so it skips its post / leash reads while no squad has a post.
## - PvP relations lane: a player squad starts PvP only while orders.pvp_intent(sq) (attack/engage/guard/blockade).
## - v0.2.1 map-command lane: SCOUT (sweep a disc with a fixed waypoint pattern, revealing its owner's fog, then
##   hold; returns fire but never chases) and BLOCKADE (form a short line across a spot and hold it; while it is
##   manned, units HOSTILE to the squad cannot step onto the line's tiles: army._enter reads `blk`). Appended at the
##   end of Kind / OPS so no saved value moves. Neither order ever runs in a fixture, so fixtures hash as before.
## Commands carry ints; JSON turns them into floats, so every field is cast with int() (as commands_army.gd).

const AD = preload("res://sim/army/army_defs.gd")
const Defs = preload("res://sim/defs.gd")
const Formations = preload("res://sim/army/formations.gd")
const CA = preload("res://sim/army/commands_army.gd")
const Air = preload("res://sim/army/air.gd")

const E_PLANES := "those are planes: give them an air order (go, strike, scout, patrol, home or base)"   # navy-n10 (navy-n11: patrol)

const SUB := AD.SUB
const TPS := AD.TPS
# --- Tunables (recommended answers; Owen has not ruled on them yet) ---
const QMAX := 8                          # orders per squad, the running one included
const QUEUE_FULL_REFUSES := true         # false: a queued order replaces the last queued one
const ARRIVE_R := 4 * SUB                # squad centre this close to the point = arrived
const STUCK_TICKS := 20 * TPS            # no progress this long (and nobody fighting) = give up, next order
const CHECK_EVERY := 8                   # each squad is checked every 8th tick, staggered by id
const GUARD_R_DEFAULT := 8               # tiles
const GUARD_R_MAX := 24
const PATROL_ENGAGE_R := 12              # tiles around a patrol waypoint the squad fights in
const HOLD_R := 2                        # tiles: post radius of a hold
const IDLE_POST_R := 2                   # tiles: post left behind by a finished move/engage/retreat
const HOLD_TICKS_MAX := 3600 * TPS
const LEASH_HOLD_FIRE := 0               # SUB past post_r a member may chase, by stance
const LEASH_DEFENSIVE := 2 * SUB
const LEASH_AGGRESSIVE := AD.LEASH_AGGRESSIVE
const OWN_ALL_OR_NOTHING := true         # one foreign squad in the selection refuses the whole command
const ATTACK_THEN_HOLD := true           # attack target down + nothing queued = hold where it fell
const PATROL_LOOP := true                # patrol waypoints cycle while only patrol points are queued
const MULTI_SPREAD := true               # several squads ordered to one point stand side by side
const STANDING_YIELDS := true            # hold-forever / guard / patrol give way to an order queued behind
const PVP_NEEDS_INTENT := true           # only attack / engage / guard orders start a fight with a player
const SCOUT_R_DEFAULT := 10              # tiles: scout area radius when the order gives none
const SCOUT_R_MAX := 32
const SCOUT_SIGHT := 10                  # tiles: fog a scouting squad uncovers round its centre (plus army vision)
const SCOUT_INNER_FROM := 2 * SCOUT_SIGHT  # radius past which the sweep adds an inner ring at r / 2
const SCOUT_ARRIVE_R := 2 * SUB          # a sweep waypoint counts as reached this close (ARRIVE_R would cut the ring short)
const BLOCKADE_HALF_DEFAULT := 3         # tiles: half-length of a clicked (not dragged) blockade line
const BLOCKADE_HALF_MAX := 6             # tiles: a dragged line is cut to at most 2 * 6 + 1 tiles
const BLOCKADE_POST_R := 3               # tiles: post radius of a blockade (it fights what comes into reach)

enum Kind { MOVE, ATTACK, ENGAGE, HOLD, PATROL, RETREAT, GUARD, SCOUT, BLOCKADE }
const KIND_NAMES := ["move", "attack", "engage", "hold", "patrol", "retreat", "guard", "scout", "blockade"]
const OPS := ["move", "attack", "engage", "hold", "patrol", "retreat", "guard", "stop", "idle", "fire_area", "scout", "blockade"]
const F_KIND := 0
const F_X := 1
const F_Y := 2
const F_X2 := 3
const F_Y2 := 4
const F_TGT := 5
const F_ARG := 6
const F_FACE := 7
const NF := 8
const NMAX := AD.SQUAD_MAX
const BIG := 1 << 50                     # JSON-exact (< 2^53)

var cap := 0
var q := PackedInt32Array()      # cap * QMAX * NF ring records
var qh := PackedInt32Array()     # ring head
var ql := PackedInt32Array()     # queued count (0 = no orders)
var st := PackedInt32Array()     # tick the head order started (hold: reached its post), -1 none
var ph := PackedInt32Array()     # head phase: 0 travelling, 1 standing (hold)
var bd := PackedInt64Array()     # best squared distance to the goal so far
var bt := PackedInt32Array()     # tick bd last improved (or someone fought)
var fc := PackedInt32Array()     # facing of the current formation (0..7)
var qfac := PackedInt32Array()   # squad faction when queued (-1); a mismatch means the id was reused
var sn := PackedInt32Array()     # member count the slot cache was built for, -1 none
var sl := PackedInt32Array()     # cap * NMAX slot index per member index
var one_point := false           # war-l4 (sim.gd, for one command): the squads all go for the point itself, not side by side
var any_queued := false          # some order was pushed since creation / load (sticky; derived, never saved)
var posted := false              # some post was set since creation / load (sticky; derived; army.gd from_dict sets it)
# blockades (derived from the saved queues, never saved or hashed; rebuilt at the end of tick() when dirty):
var blk := {}                    # tile key (ty * WORLD_W + tx) -> faction of the manned blockade on it
var blk_on := false              # blk is non-empty (army._enter's one-bool fast path)
var _blk_any := false            # some blockade order was pushed since creation / load (sticky)
var _blk_dirty := false
var _ids := PackedInt32Array()
var _sids := PackedInt32Array()
var _roles := PackedInt32Array()
var _px := PackedInt32Array()
var _py := PackedInt32Array()
var _out := PackedInt32Array()

# --- Commands -----------------------------------------------------------------------------------------

## commands_army.army_order plus "q" (shift-queue) and "arg" (guard radius tiles / hold ticks, 0 = default).
static func order(t: int, squads: Array, op: String, x: int = -1, y: int = -1, queued: bool = false, arg: int = 0,
		x2: int = -1, y2: int = -1, target: int = -1) -> Dictionary:
	var d: Dictionary = CA.army_order(t, squads, op, x, y, x2, y2, target)
	d["q"] = queued
	d["arg"] = arg
	return d

static func _num(v) -> bool:
	return typeof(v) == TYPE_INT or typeof(v) == TYPE_FLOAT

static func validate(cmd: Dictionary) -> String:
	var op := String(cmd.get("op", ""))
	if not OPS.has(op):
		return "unknown order"
	if typeof(cmd.get("squads")) != TYPE_ARRAY or (cmd.squads as Array).is_empty():
		return "no squads selected"
	for s in cmd.squads:
		if not _num(s):
			return "bad squad"
	for k in ["x", "y", "x2", "y2", "target", "arg"]:
		if cmd.has(k) and not _num(cmd[k]):
			return "bad order field"
	if cmd.has("q") and typeof(cmd.q) != TYPE_BOOL and not _num(cmd.q):
		return "bad order field"
	var x := int(cmd.get("x", -1))
	var y := int(cmd.get("y", -1))
	if (op == "move" or op == "engage" or op == "patrol" or op == "guard" or op == "fire_area" or op == "scout" \
			or op == "blockade") and x < 0:
		return "no destination"
	if x >= 0 and (y < 0 or y >= Defs.WORLD_H):
		return "bad destination"
	if op == "blockade" and int(cmd.get("x2", -1)) >= 0 and (int(cmd.get("y2", -1)) < 0 or int(cmd.get("y2", -1)) >= Defs.WORLD_H):
		return "bad destination"
	if op == "attack" and int(cmd.get("target", -1)) < 0:
		return "no target"
	var arg := int(cmd.get("arg", 0))
	if op == "guard" and (arg < 0 or arg > GUARD_R_MAX):
		return "bad guard radius"
	if op == "hold" and (arg < 0 or arg > HOLD_TICKS_MAX):
		return "bad hold time"
	if op == "scout" and (arg < 0 or arg > SCOUT_R_MAX):
		return "bad scout radius"
	return ""

## "" when player `by` may order every squad in ids (< 0 = the world / AI: always).
func own_ok(army, by: int, ids: PackedInt32Array) -> String:
	if by < 0:
		return ""
	for sq in ids:
		var f: int = army.squads.faction[sq]
		if AD.faction_pid(f) != by:
			return "not your squad"
	return ""

## Apply an army_order from player `by`. Returns "" or the refusal reason. All-or-nothing.
func apply_order(army, cmd: Dictionary, by: int) -> String:
	var e := validate(cmd)
	if e != "":
		return e
	var S = army.squads
	_ids.clear()
	for s in cmd.squads:
		var sq := int(s)
		if S.is_live(sq) and not _ids.has(sq):
			_ids.append(sq)
	_ids.sort()
	if _ids.is_empty():
		return "no such squad"
	e = own_ok(army, by, _ids)
	if e != "" and OWN_ALL_OR_NOTHING:
		return e
	if e != "":
		var keep := PackedInt32Array()
		for sq in _ids:
			if by < 0 or AD.faction_pid(S.faction[sq]) == by:
				keep.append(sq)
		_ids = keep
		if _ids.is_empty():
			return e
	for sq in _ids:     # navy-n10: based planes fly air orders (air.gd), never think / act: refused, not ignored
		for u in S.members[sq]:
			if army.is_live(u) and Air.based(army, u):
				return E_PLANES
	var op := String(cmd.op)
	if op == "stop" or op == "idle":
		for sq in _ids:
			clear(sq)
			S.post_x[sq] = -1
			S.post_y[sq] = -1
			S.post_r[sq] = 0
			army.set_order(sq, AD.Op.IDLE, -1, -1)
		return ""
	if op == "fire_area":
		# v0.2.1 (L6 hook): a barrage on tile (x, y); immediate (never queued): its indirect guns walk into range and
		# shell the tile until the squad gets another order (combat.gd fire_area / fire_area_act)
		for sq in _ids:
			clear(sq)
			S.post_x[sq] = -1
			S.post_y[sq] = -1
			S.post_r[sq] = 0
			army.set_order(sq, AD.Op.FIRE_AREA, posmod(int(cmd.get("x", -1)), Defs.WORLD_W), int(cmd.get("y", -1)))
		return ""
	var kind := KIND_NAMES.find(op)
	var queued := bool(cmd.get("q", false))
	var x := int(cmd.get("x", -1))
	var y := int(cmd.get("y", -1))
	var x2 := int(cmd.get("x2", -1))
	var y2 := int(cmd.get("y2", -1))
	var tgt := int(cmd.get("target", -1))
	var arg := int(cmd.get("arg", 0))
	if kind == Kind.GUARD and arg == 0:
		arg = GUARD_R_DEFAULT
	if kind == Kind.SCOUT:
		arg = SCOUT_R_DEFAULT if arg == 0 else arg
		tgt = 0          # F_TGT of a scout record = index of its current sweep waypoint
	var bh := Vector2i.ZERO      # blockade: half-vector (tiles) from the line's middle to its second end
	if kind == Kind.BLOCKADE:
		tgt = -1
		arg = 0
		if x2 >= 0:
			var hx := posmod(x2 - x + Defs.WORLD_W / 2, Defs.WORLD_W) - Defs.WORLD_W / 2
			bh = Vector2i(hx / 2, (y2 - y) / 2)
		if bh == Vector2i.ZERO:
			# a click (or a drag too short to make a line): a line across the squad's way to the spot
			x2 = -1
			y2 = -1
			var cb := _centre(army, _ids[0])
			var fb := 6
			if cb.x >= 0:
				fb = Formations.facing_to(Defs.wrap_delta_sub(x * SUB + SUB / 2, cb.x), y * SUB + SUB / 2 - cb.y)
			var sb := posmod(fb + 2, 8)
			bh = Vector2i((int(Formations.DIR_X[sb]) * BLOCKADE_HALF_DEFAULT + 128) >> 8,
					(int(Formations.DIR_Y[sb]) * BLOCKADE_HALF_DEFAULT + 128) >> 8)
		var bm := maxi(absi(bh.x), absi(bh.y))
		if bm > BLOCKADE_HALF_MAX:
			bh = Vector2i(bh.x * BLOCKADE_HALF_MAX / bm, bh.y * BLOCKADE_HALF_MAX / bm)
		if x2 < 0:
			x2 = posmod(x + bh.x, Defs.WORLD_W)     # the drag facing below sees the line, its middle stays at (x, y)
			y2 = clampi(y + bh.y, 0, Defs.WORLD_H - 1)
			x = posmod(x - bh.x, Defs.WORLD_W)
			y = clampi(y - bh.y, 0, Defs.WORLD_H - 1)
	if kind == Kind.ATTACK and (tgt >= army.n or not army.is_live(tgt)):
		return "no target"
	var face := -1
	if x >= 0 and x2 >= 0:
		var dxw := posmod(x2 - x + Defs.WORLD_W / 2, Defs.WORLD_W) - Defs.WORLD_W / 2
		face = Formations.drag_facing(0, y, dxw, y2)
		x = posmod(x + dxw / 2, Defs.WORLD_W)
		y = (y + y2) / 2
	elif x >= 0:
		var c0 := _centre(army, _ids[0])
		if c0.x >= 0:
			face = Formations.facing_to(Defs.wrap_delta_sub(x * SUB + SUB / 2, c0.x), y * SUB + SUB / 2 - c0.y)
	# all-or-nothing pre-pass: queue room and retreat points
	for sq in _ids:
		_ensure(sq)
		var need := 2 if kind == Kind.PATROL and (not queued or ql[sq] == 0) else 1
		if queued and ql[sq] + need > QMAX and QUEUE_FULL_REFUSES:
			return "order queue full"
		if kind == Kind.RETREAT and x < 0 and S.rally_x[sq] < 0 and S.post_x[sq] < 0:
			return "no retreat point"
		if x >= 0 and kind != Kind.ATTACK and _swims(army, sq):
			# swimmers cross rivers and narrow lakes only: no plan with more open water than SWIM_RUN_MAX tiles in a row
			var c := _centre(army, sq)
			if c.x >= 0 and army.los.max_water_run(c.x / SUB, c.y / SUB, x, y, Defs.SWIM_RUN_MAX) > Defs.SWIM_RUN_MAX:
				return "too much water to swim (build a bridge)"
	var gap := 0
	if MULTI_SPREAD and _ids.size() > 1 and x >= 0 and kind != Kind.PATROL and not one_point:
		for sq in _ids:
			var w: int = Formations.width(S.form[sq], S.members[sq].size()) * int(AD.FORMS[S.form[sq]].spacing)
			gap = maxi(gap, w + 2)
	var side := posmod(maxi(face, 0) + 2, 8)
	for k in _ids.size():
		var sq := _ids[k]
		var tx := x
		var ty := y
		if gap > 0:
			var off := ((2 * k - (_ids.size() - 1)) * gap) / 2
			tx = posmod(tx + ((int(Formations.DIR_X[side]) * off + 128) >> 8), Defs.WORLD_W)
			ty = clampi(ty + ((int(Formations.DIR_Y[side]) * off + 128) >> 8), 0, Defs.WORLD_H - 1)
		if tx < 0 and (kind == Kind.RETREAT or kind == Kind.HOLD):
			var p := Vector2i(-1, -1)
			if kind == Kind.RETREAT:
				p = Vector2i(S.rally_x[sq], S.rally_y[sq]) if S.rally_x[sq] >= 0 else Vector2i(S.post_x[sq], S.post_y[sq])
			else:
				p = _centre(army, sq)
			if p.x < 0:
				continue
			tx = p.x / SUB
			ty = p.y / SUB
		if not queued:
			clear(sq)
		elif ql[sq] + 1 > QMAX:
			ql[sq] -= 1      # QUEUE_FULL_REFUSES == false: replace the last queued order
		if qfac[sq] < 0:
			qfac[sq] = S.faction[sq]
		var was := ql[sq]
		if kind == Kind.BLOCKADE:
			# the record keeps the line's middle (x, y) and its second end (x2, y2); the first end mirrors it
			_blk_any = true
			_push(sq, kind, tx, ty, posmod(tx + bh.x, Defs.WORLD_W), clampi(ty + bh.y, 0, Defs.WORLD_H - 1), -1, 0, face)
		else:
			_push(sq, kind, tx, ty, x2, y2, tgt, arg, face)
		if kind == Kind.PATROL and was == 0:
			var c := _centre(army, sq)
			if c.x >= 0:
				_push(sq, Kind.PATROL, c.x / SUB, c.y / SUB, -1, -1, -1, 0, -1)
		if was == 0:
			_start(army, sq)
	return ""

## Does any soldier of squad sq swim (Units.swm)?
func _swims(army, sq: int) -> bool:
	for u in army.squads.members[sq]:
		if int(army.swm[u]) != 0:
			return true
	return false

# --- Queue ----------------------------------------------------------------------------------------------

func _ensure(sq: int) -> void:
	if sq < cap:
		return
	var old := cap
	cap = sq + 1
	q.resize(cap * QMAX * NF)
	qh.resize(cap)
	ql.resize(cap)
	st.resize(cap)
	ph.resize(cap)
	bd.resize(cap)
	bt.resize(cap)
	fc.resize(cap)
	qfac.resize(cap)
	sn.resize(cap)
	sl.resize(cap * NMAX)
	for s in range(old, cap):
		clear(s)

func _rec(sq: int, i: int) -> int:
	return (sq * QMAX + (qh[sq] + i) % QMAX) * NF

func _push(sq: int, kind: int, x: int, y: int, x2: int, y2: int, tgt: int, arg: int, face: int) -> void:
	var b := _rec(sq, ql[sq])
	q[b + F_KIND] = kind
	q[b + F_X] = x
	q[b + F_Y] = y
	q[b + F_X2] = x2
	q[b + F_Y2] = y2
	q[b + F_TGT] = tgt
	q[b + F_ARG] = arg
	q[b + F_FACE] = face
	ql[sq] += 1
	any_queued = true

## Forget every order of squad sq (squads.destroy, a reused id, stop). Posts are the squad's own.
func clear(sq: int) -> void:
	if sq < 0 or sq >= cap:
		return
	qh[sq] = 0
	ql[sq] = 0
	st[sq] = -1
	ph[sq] = 0
	bd[sq] = BIG
	bt[sq] = 0
	fc[sq] = 0
	qfac[sq] = -1
	sn[sq] = -1
	if _blk_any:
		_blk_dirty = true

func queue_len(sq: int) -> int:
	return ql[sq] if sq >= 0 and sq < cap else 0

## Kind of the running order, -1 none.
func head_kind(sq: int) -> int:
	return q[_rec(sq, 0) + F_KIND] if queue_len(sq) > 0 else -1

func pvp_intent(sq: int) -> bool:
	if not PVP_NEEDS_INTENT:
		return true
	var k := head_kind(sq)
	return k == Kind.ATTACK or k == Kind.ENGAGE or k == Kind.GUARD or k == Kind.BLOCKADE

# --- Running orders -------------------------------------------------------------------------------------

static func _leash(stance: int) -> int:
	return LEASH_HOLD_FIRE if stance == AD.Stance.HOLD_FIRE else (LEASH_DEFENSIVE if stance == AD.Stance.DEFENSIVE else LEASH_AGGRESSIVE)

## True when a member of sq may fight something at (px, py) SUB: inside its post radius plus the stance leash.
func leash_ok(army, sq: int, px: int, py: int) -> bool:
	var S = army.squads
	if sq < 0 or S.post_x[sq] < 0:
		return true
	var lim: int = S.post_r[sq] + _leash(S.stance[sq])
	var dx := Defs.wrap_delta_sub(px, S.post_x[sq])
	var dy: int = py - S.post_y[sq]
	return dx * dx + dy * dy <= lim * lim

## Middle of the squad's standing members (SUB), (-1, -1) if none.
func _centre(army, sq: int) -> Vector2i:
	var m: PackedInt32Array = army.squads.members[sq]
	var rx := -1
	var sx := 0
	var sy := 0
	var c := 0
	for u in m:
		var s: int = army.state[u]
		if s == AD.St.FREE or s == AD.St.DOWNED:
			continue
		var ux: int = army.x[u]
		var uy: int = army.y[u]
		if rx < 0:
			rx = ux
		sx += Defs.wrap_delta_sub(ux, rx)
		sy += uy
		c += 1
	if c == 0:
		return Vector2i(-1, -1)
	return Vector2i(posmod(rx + sx / c, Defs.WORLD_W_SUB), sy / c)

func _set_post(S, sq: int, tx: int, ty: int, r: int) -> void:
	posted = true
	S.post_x[sq] = tx * SUB + SUB / 2
	S.post_y[sq] = ty * SUB + SUB / 2
	S.post_r[sq] = r

func _start(army, sq: int) -> void:
	var S = army.squads
	var b := _rec(sq, 0)
	var k := q[b + F_KIND]
	var tx := q[b + F_X]
	var ty := q[b + F_Y]
	st[sq] = army.now
	ph[sq] = 0
	bd[sq] = BIG
	bt[sq] = army.now
	sn[sq] = -1
	var c := _centre(army, sq)
	if q[b + F_FACE] >= 0:
		fc[sq] = q[b + F_FACE]
	elif tx >= 0 and c.x >= 0:
		fc[sq] = Formations.facing_to(Defs.wrap_delta_sub(tx * SUB + SUB / 2, c.x), ty * SUB + SUB / 2 - c.y)
	match k:
		Kind.MOVE, Kind.ENGAGE, Kind.RETREAT:
			S.post_x[sq] = -1
			S.post_y[sq] = -1
			army.set_order(sq, AD.Op.MOVE if k == Kind.MOVE else (AD.Op.ENGAGE if k == Kind.ENGAGE else AD.Op.RETREAT), tx, ty)
		Kind.PATROL:
			_set_post(S, sq, tx, ty, PATROL_ENGAGE_R * SUB)
			army.set_order(sq, AD.Op.ENGAGE, tx, ty)
		Kind.GUARD:
			_set_post(S, sq, tx, ty, q[b + F_ARG] * SUB)
			army.set_order(sq, AD.Op.ENGAGE, tx, ty)
		Kind.SCOUT:
			S.post_x[sq] = -1
			S.post_y[sq] = -1
			var w := scout_wp(b, q[b + F_TGT])
			army.set_order(sq, AD.Op.MOVE, w.x, w.y)
		Kind.HOLD, Kind.BLOCKADE:
			_set_post(S, sq, tx, ty, (BLOCKADE_POST_R if k == Kind.BLOCKADE else HOLD_R) * SUB)
			if k == Kind.BLOCKADE:
				_blk_dirty = true
			var dx := Defs.wrap_delta_sub(tx * SUB + SUB / 2, c.x) if c.x >= 0 else 0
			var dy := ty * SUB + SUB / 2 - c.y if c.x >= 0 else 0
			if dx * dx + dy * dy > ARRIVE_R * ARRIVE_R:
				army.set_order(sq, AD.Op.MOVE, tx, ty)
			else:
				ph[sq] = 1
				army.set_order(sq, AD.Op.HOLD, tx, ty)
		Kind.ATTACK:
			var v := q[b + F_TGT]
			S.post_x[sq] = -1
			S.post_y[sq] = -1
			if v >= 0 and v < army.n and army.is_live(v):
				var vx: int = army.x[v]
				var vy: int = army.y[v]
				army.set_order(sq, AD.Op.ATTACK, vx / SUB, vy / SUB, v)

## Check squad sq: advance its queue on arrival / timeout / target down, keep members on their leash.
func _check(army, sq: int) -> void:
	var S = army.squads
	if ql[sq] > 0:
		if S.alive[sq] == 0 or S.faction[sq] != qfac[sq]:
			clear(sq)
			return
		if st[sq] < 0:
			_start(army, sq)
		var b := _rec(sq, 0)
		var k := q[b + F_KIND]
		var done := false
		var fighting := false
		for u in S.members[sq]:
			if army.state[u] == AD.St.FIGHT:
				fighting = true
				break
		match k:
			Kind.ATTACK:
				var v := q[b + F_TGT]
				if v >= 0 and v < army.n and army.is_live(v) and army.state[v] != AD.St.DOWNED:
					S.ox[sq] = army.x[v]
					S.oy[sq] = army.y[v]
				else:
					done = true
			Kind.GUARD:
				done = STANDING_YIELDS and ql[sq] > 1
			Kind.SCOUT:
				_scout_reveal(army, sq)
				if ph[sq] == 1:
					done = STANDING_YIELDS and ql[sq] > 1
				else:
					_scout_no_chase(army, sq)
					if _travel_done(army, sq, false, SCOUT_ARRIVE_R):
						var i := q[b + F_TGT]
						if i >= scout_n(q[b + F_ARG]) - 1:
							ph[sq] = 1      # swept: hold the middle of the area
							st[sq] = army.now
							_set_post(S, sq, q[b + F_X], q[b + F_Y], HOLD_R * SUB)
							army.set_order(sq, AD.Op.HOLD, q[b + F_X], q[b + F_Y])
						else:
							q[b + F_TGT] = i + 1
							bd[sq] = BIG
							bt[sq] = army.now
							var w := scout_wp(b, i + 1)
							army.set_order(sq, AD.Op.MOVE, w.x, w.y)
			Kind.BLOCKADE:
				if ph[sq] == 1:
					done = STANDING_YIELDS and ql[sq] > 1
				elif _travel_done(army, sq, fighting):
					ph[sq] = 1      # on the line: from now on hostiles cannot cross it
					st[sq] = army.now
					_blk_dirty = true
					army.set_order(sq, AD.Op.HOLD, q[b + F_X], q[b + F_Y])
			Kind.HOLD:
				if ph[sq] == 1:
					var hold_t := q[b + F_ARG]
					done = (hold_t > 0 and army.now - st[sq] >= hold_t) or (hold_t == 0 and STANDING_YIELDS and ql[sq] > 1)
				elif _travel_done(army, sq, fighting):
					ph[sq] = 1
					st[sq] = army.now
					army.set_order(sq, AD.Op.HOLD, q[b + F_X], q[b + F_Y])
			_:
				done = _travel_done(army, sq, fighting) and not ((k == Kind.ENGAGE or k == Kind.PATROL) and fighting)
		if done:
			_advance(army, sq, k)
	_leash_members(army, sq)

func _travel_done(army, sq: int, fighting: bool, arrive: int = ARRIVE_R) -> bool:
	var S = army.squads
	var c := _centre(army, sq)
	if c.x < 0 or S.ox[sq] < 0:
		return true
	var dx := Defs.wrap_delta_sub(S.ox[sq], c.x)
	var dy: int = S.oy[sq] - c.y
	var d := dx * dx + dy * dy
	if d <= arrive * arrive:
		return true
	if fighting or d < bd[sq]:
		bd[sq] = mini(d, bd[sq])
		bt[sq] = army.now
		return false
	return army.now - bt[sq] >= STUCK_TICKS

func _advance(army, sq: int, k: int) -> void:
	var S = army.squads
	var b := _rec(sq, 0)
	var px := q[b + F_X]
	var py := q[b + F_Y]
	var parg := q[b + F_ARG]
	qh[sq] = (qh[sq] + 1) % QMAX
	ql[sq] -= 1
	if k == Kind.BLOCKADE:
		_blk_dirty = true
	if k == Kind.PATROL and PATROL_LOOP and ql[sq] > 0:
		var all_patrol := true
		for i in ql[sq]:
			if q[_rec(sq, i) + F_KIND] != Kind.PATROL:
				all_patrol = false
				break
		if all_patrol:
			_push(sq, Kind.PATROL, px, py, -1, -1, -1, parg, -1)
	if ql[sq] > 0:
		_start(army, sq)
		return
	# queue empty: leave a post behind
	var keep_fac := qfac[sq]
	clear(sq)
	qfac[sq] = keep_fac
	if k == Kind.ATTACK:
		if ATTACK_THEN_HOLD and S.ox[sq] >= 0:
			var hx: int = S.ox[sq] / SUB
			var hy: int = S.oy[sq] / SUB
			_set_post(S, sq, hx, hy, HOLD_R * SUB)
			army.set_order(sq, AD.Op.HOLD, hx, hy)
	elif k == Kind.SCOUT or k == Kind.BLOCKADE:
		_set_post(S, sq, px, py, HOLD_R * SUB)      # (only when told to stop by a queued order that then ended)
	elif k == Kind.MOVE or k == Kind.ENGAGE or k == Kind.RETREAT:
		_set_post(S, sq, px, py, IDLE_POST_R * SUB)
		if k == Kind.RETREAT:
			army.set_order(sq, AD.Op.HOLD, px, py)

## Backstop for the leash until army.gd honours leash_ok in _pick: drop targets that pulled a member too far.
func _leash_members(army, sq: int) -> void:
	var S = army.squads
	if S.post_x[sq] < 0:
		return
	for u in S.members[sq]:
		var v: int = army.target[u]
		if v >= 0 and not leash_ok(army, sq, army.x[v], army.y[v]):
			army.release_target(u)
			army.stand[u] = 0

## Run once per tick (army.tick, after `now` is set). Each squad is looked at every CHECK_EVERY ticks.
func tick(army, now: int) -> void:
	if cap == 0 or not (any_queued or posted):
		return     # no squad was ever queued an order or given a post (slot_goal alone grows cap)
	var n := mini(cap, int(army.squads.n))
	for sq in range(posmod(-now, CHECK_EVERY), n, CHECK_EVERY):
		if ql[sq] > 0 or (posted and army.squads.post_x[sq] >= 0):
			_check(army, sq)
	if _blk_dirty:
		_blk_rebuild(army)

# --- Scout / blockade -------------------------------------------------------------------------------------

## Number of sweep waypoints of a scout of radius r: the middle, a ring of 8 at r (plus one of 8 at r / 2 when r
## is past SCOUT_INNER_FROM), and the middle again (where it then holds).
static func scout_n(r: int) -> int:
	return 18 if r > SCOUT_INNER_FROM else 10

## Waypoint i (tiles) of the scout record at q offset b. Fixed pattern: middle, inner ring, outer ring, middle.
## The rings start east and go round in Formations.DIR order (integers only).
func scout_wp(b: int, i: int) -> Vector2i:
	return scout_point(q[b + F_X], q[b + F_Y], q[b + F_ARG], i)

static func scout_point(cx: int, cy: int, r: int, i: int) -> Vector2i:
	var n := scout_n(r)
	if i <= 0 or i >= n - 1:
		return Vector2i(cx, cy)
	var rr := r
	var d := i - 1
	if n == 18:
		rr = r / 2 if d < 8 else r
		d = d % 8
	return Vector2i(posmod(cx + ((int(Formations.DIR_X[d]) * rr + 128) >> 8), Defs.WORLD_W),
			clampi(cy + ((int(Formations.DIR_Y[d]) * rr + 128) >> 8), 0, Defs.WORLD_H - 1))

## A scouting squad uncovers its owner's fog round its centre (on top of v0.2.0 army vision: every unit of mine sees
## Explore.ARMY_VISION round itself; the scout order sweeps that sight out over the ring). Idempotent: explore.reveal_disc only marks cells not yet explored.
func _scout_reveal(army, sq: int) -> void:
	var s = army.sim
	if s == null:
		return
	var pid := AD.faction_pid(army.squads.faction[sq])
	if pid < 0 or pid >= s.players.size():
		return
	var ex = s.players[pid].explore
	if ex == null:
		return
	var c := _centre(army, sq)
	if c.x >= 0:
		ex.reveal_disc(s.world, c.x / SUB, c.y / SUB, SCOUT_SIGHT)

## A scout returns fire but never chases: drop any target past a member's reach (plus a step).
func _scout_no_chase(army, sq: int) -> void:
	for u in army.squads.members[sq]:
		var v: int = army.target[u]
		if v < 0:
			continue
		var lim: int = army.reach_of(u, 0) + 2 * SUB
		var dx := Defs.wrap_delta_sub(army.x[v], army.x[u])
		var dy: int = army.y[v] - army.y[u]
		if dx * dx + dy * dy > lim * lim:
			army.release_target(u)
			army.stand[u] = 0

## Ends (tiles) of the blockade record at q offset b: [x1, y1, x2, y2]; the first end mirrors the second about the middle.
func blockade_ends(b: int) -> PackedInt32Array:
	var mx := q[b + F_X]
	var my := q[b + F_Y]
	var hx := posmod(q[b + F_X2] - mx + Defs.WORLD_W / 2, Defs.WORLD_W) - Defs.WORLD_W / 2
	var hy := q[b + F_Y2] - my
	return PackedInt32Array([posmod(mx - hx, Defs.WORLD_W), clampi(my - hy, 0, Defs.WORLD_H - 1), q[b + F_X2], q[b + F_Y2]])

## Ends of squad sq's running blockade (empty when its head order is not a blockade).
func blockade_of(sq: int) -> PackedInt32Array:
	if head_kind(sq) != Kind.BLOCKADE:
		return PackedInt32Array()
	return blockade_ends(_rec(sq, 0))

## True while squad sq stands on its blockade line (hostiles are kept off it).
func blockade_manned(army, sq: int) -> bool:
	return head_kind(sq) == Kind.BLOCKADE and ph[sq] == 1 and int(army.squads.alive[sq]) > 0

## Tiles of the line (x1, y1) -> (x2, y2), 4-connected (a corner step adds the tile beside it, so nothing slips
## through diagonally). Appends (tx, ty) pairs to out.
static func line_tiles(x1: int, y1: int, x2: int, y2: int, out: PackedInt32Array) -> void:
	var dx := posmod(x2 - x1 + Defs.WORLD_W / 2, Defs.WORLD_W) - Defs.WORLD_W / 2
	var dy := y2 - y1
	var n := maxi(absi(dx), absi(dy))
	var px := 0
	var py := 0
	for i in n + 1:
		var ox := (2 * dx * i + n) / (2 * n) if n > 0 and dx >= 0 else (-((-2 * dx * i + n) / (2 * n)) if n > 0 else 0)
		var oy := (2 * dy * i + n) / (2 * n) if n > 0 and dy >= 0 else (-((-2 * dy * i + n) / (2 * n)) if n > 0 else 0)
		if i > 0 and ox != px and oy != py:
			out.append(posmod(x1 + ox, Defs.WORLD_W))
			out.append(y1 + py)
		out.append(posmod(x1 + ox, Defs.WORLD_W))
		out.append(y1 + oy)
		px = ox
		py = oy

## Rebuild `blk` from the manned blockades, squads ascending (the lowest squad keeps a shared tile).
func _blk_rebuild(army) -> void:
	_blk_dirty = false
	blk.clear()
	var n := mini(cap, int(army.squads.n))
	var t := PackedInt32Array()
	for sq in n:
		if ql[sq] == 0 or not blockade_manned(army, sq):
			continue
		var e := blockade_ends(_rec(sq, 0))
		t.clear()
		line_tiles(e[0], e[1], e[2], e[3], t)
		var f: int = army.squads.faction[sq]
		for i in range(0, t.size(), 2):
			if t[i + 1] < 0 or t[i + 1] >= Defs.WORLD_H:
				continue
			var key := t[i + 1] * Defs.WORLD_W + t[i]
			if not blk.has(key):
				blk[key] = f
	blk_on = not blk.is_empty()

## army.gd's existing once-a-second hook; the queues run from tick().
func squad_second(_army, _sq: int) -> void:
	pass

## Formation slot goal (SUB) of member u of squad sq around the current order point (or the post).
func slot_goal(army, sq: int, u: int) -> Vector2i:
	var S = army.squads
	var cx: int = S.ox[sq] if S.ox[sq] >= 0 else S.post_x[sq]
	var cy: int = S.oy[sq] if S.ox[sq] >= 0 else S.post_y[sq]
	if cx < 0:
		return Vector2i(army.x[u], army.y[u])
	_ensure(sq)
	var m: PackedInt32Array = S.members[sq]
	var cnt := mini(m.size(), NMAX)
	if sn[sq] != m.size():
		_sids = m.slice(0, cnt)
		_roles.resize(cnt)
		_px.resize(cnt)
		_py.resize(cnt)
		for i in cnt:
			var f: int = army.flags[_sids[i]]
			_roles[i] = Formations.Role.MEDIC if (f & AD.F_HEALER) != 0 else (Formations.Role.RANGED if (f & AD.F_RANGED) != 0 else Formations.Role.MELEE)
			_px[i] = Defs.wrap_delta_sub(army.x[_sids[i]], cx)
			_py[i] = int(army.y[_sids[i]]) - cy
		Formations.assign(S.form[sq], fc[sq], _sids, _roles, _px, _py, _sids.find(int(S.leader[sq])), _out)
		for i in NMAX:
			sl[sq * NMAX + i] = _out[i] if i < cnt else -1
		sn[sq] = m.size()
	var idx := m.find(u)
	var s := sl[sq * NMAX + idx] if idx >= 0 and idx < NMAX else -1
	if s < 0:
		return Vector2i(cx, cy)
	var off := Formations.slot(S.form[sq], cnt, fc[sq], s)
	return Vector2i(posmod(cx + off.x, Defs.WORLD_W_SUB), clampi(cy + off.y, 0, Defs.WORLD_H_SUB - 1))

# --- Save / hash ----------------------------------------------------------------------------------------

func _row(sq: int) -> Array:
	var r := [sq, qfac[sq], st[sq], ph[sq], bd[sq], bt[sq], fc[sq], sn[sq], ql[sq]]
	for i in ql[sq]:
		var b := _rec(sq, i)
		for f in NF:
			r.append(q[b + f])
	if sn[sq] >= 0:
		for i in NMAX:
			r.append(sl[sq * NMAX + i])
	return r

## Empty when no squad has orders or a slot cache (so a peaceful game hashes as before). Squads ascending.
func canonical() -> PackedInt32Array:
	var out := PackedInt32Array()
	for sq in cap:
		if ql[sq] > 0 or sn[sq] >= 0:
			var r := _row(sq)
			r[4] = mini(int(r[4]), 0x7fffffff)    # best distance: BIG (none yet) or a squared SUB distance
			for v in r:
				out.append(int(v))
	return out

func to_dict() -> Dictionary:
	var rows := []
	for sq in cap:
		if ql[sq] > 0 or sn[sq] >= 0 or qfac[sq] >= 0:     # (through with its orders: whose it was is hashed again with its next slots)
			rows.append(_row(sq))
	return {} if rows.is_empty() else {"v": 1, "rows": rows}

func from_dict(d: Dictionary) -> void:
	cap = 0
	any_queued = false
	posted = false     # army.gd from_dict sets it from the loaded squads' posts
	blk.clear()
	blk_on = false
	_blk_any = false
	_blk_dirty = false
	q.resize(0)
	qh.resize(0)
	ql.resize(0)
	st.resize(0)
	ph.resize(0)
	bd.resize(0)
	bt.resize(0)
	fc.resize(0)
	qfac.resize(0)
	sn.resize(0)
	sl.resize(0)
	for r in d.get("rows", []):
		var sq := int(r[0])
		_ensure(sq)
		qfac[sq] = int(r[1])
		st[sq] = int(r[2])
		ph[sq] = int(r[3])
		bd[sq] = int(r[4])
		bt[sq] = int(r[5])
		fc[sq] = int(r[6])
		sn[sq] = int(r[7])
		var n := int(r[8])
		qh[sq] = 0
		ql[sq] = 0
		for i in n:
			var o := 9 + i * NF
			_push(sq, int(r[o]), int(r[o + 1]), int(r[o + 2]), int(r[o + 3]), int(r[o + 4]), int(r[o + 5]), int(r[o + 6]), int(r[o + 7]))
			if int(r[o]) == Kind.BLOCKADE:
				_blk_any = true
				_blk_dirty = true     # rebuilt at the next tick, before any unit steps
		if sn[sq] >= 0:
			var o2 := 9 + n * NF
			for i in NMAX:
				sl[sq * NMAX + i] = int(r[o2 + i])
