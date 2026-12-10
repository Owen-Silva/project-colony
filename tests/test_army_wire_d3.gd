extends RefCounted

## Army wire D3 (lane army-wire-d3): the trap strike-back through damage_trap's PvP gate (H5c), bandits stepping
## around armed traps (H7b) and the "No way out" note for gateless enclosures (H13).

const Defs = preload("res://sim/defs.gd")
const Commands = preload("res://sim/commands.gd")
const Rel = preload("res://sim/army/relations.gd")
const AD = preload("res://sim/army/army_defs.gd")
const Walls = preload("res://sim/army/walls.gd")
const Defences = preload("res://sim/army/defences.gd")
const Combat = preload("res://sim/army/combat.gd")
const WB = preload("res://tests/test_army_wire_b.gd")
const TD = preload("res://tests/test_army_defences.gd")
const Core = preload("res://tests/test_army_core.gd")
const WD2 = preload("res://tests/test_army_wire_defences2.gd")

const SEED_D3 := 7311
const BX := TD.BX
const BY := TD.BY

# --- helpers -------------------------------------------------------------------------------------------------------

## Trap hp (milli) at a tile; -1 when there is no trap.
static func _trap_hp(d, tx: int, ty: int) -> int:
	var i: int = Defences._find(d.r_key, Defences.tkey(tx, ty))
	return int(d.r_hp[i]) if i >= 0 else -1

## Re-arm the trap at a tile and make it scan on the next tick.
static func _rearm(d, tx: int, ty: int) -> void:
	var i: int = Defences._find(d.r_key, Defences.tkey(tx, ty))
	if i >= 0:
		d.r_armed[i] = 1
		d.r_next[i] = 0

## One blow of unit u against a trap (combat.gd strike_wall's maths, no armour).
static func _blow(a, u: int) -> int:
	return Combat.damage_q(int(a.dmg[u]) * AD.MILLI * int(a.strc[u]) / 1000, AD.HIT_MAX, 100, 0, 1000,
			Defences.TRAP_HP * AD.MILLI) >> AD.FRAC_BITS

static func _arena_defences(a) -> Defences:
	var d := Defences.new()
	d.set_walls(Walls.new())
	d.set_army(a)
	return d

# --- Job 1: the victim strikes back at the trap (damage_trap path) -------------------------------------------------

func test_wd3_bandit_strikes_back_at_trap(t) -> void:
	var a = TD._arena()
	var d := _arena_defences(a)
	var full := Defences.TRAP_HP * AD.MILLI
	for dx in [1, 3, 5, 7]:
		t.check(d.add_trap(BX + dx, BY, 0, 0) == "", "trap at +%d" % dx)
	d.r_hp[Defences._find(d.r_key, Defences.tkey(BX + 3, BY))] = 1000   # one blow from broken
	var b1: int = TD._put(a, "bandit_thug", AD.Faction.BANDIT, BX + 1, BY)
	var b3: int = TD._put(a, "bandit_thug", AD.Faction.BANDIT, BX + 3, BY)
	var b5: int = TD._put(a, "bandit_boss", AD.Faction.BANDIT, BX + 5, BY)
	var b7: int = TD._put(a, "bandit_thug", AD.Faction.BANDIT, BX + 7, BY)
	a.hp[b7] = 1000   # the trap drops it: a downed victim does not strike back
	TD._run(d, a, 0, 1)
	t.check(not d.trap_armed(BX + 1, BY) and a.hp[b1] < a.hpmax[b1], "the trap fires on the bandit")
	t.check(_trap_hp(d, BX + 1, BY) == full - _blow(a, b1) and _blow(a, b1) > 0,
		"the bandit's blow back damages the trap (%d of %d)" % [_trap_hp(d, BX + 1, BY), full])
	t.check(not d.has_trap(BX + 3, BY) and a.hp[b3] < a.hpmax[b3], "a weak trap fires, then breaks under the blow back")
	t.check(not d.trap_armed(BX + 5, BY) and a.hp[b5] < a.hpmax[b5] and _trap_hp(d, BX + 5, BY) == full - _blow(a, b5),
		"the trap after a broken one is still scanned the same tick")
	var st7: int = a.state[b7]
	t.check(_trap_hp(d, BX + 7, BY) == full and (st7 == AD.St.DOWNED or st7 == AD.St.FREE),
		"a victim the trap drops does not strike back")
	t.check(d.r_key.size() == 3, "only the broken trap left (%d rows)" % d.r_key.size())
	# beasts and the owner's own side never spring it, so never hit it either
	var d2 := _arena_defences(a)
	t.check(d2.add_trap(BX - 4, BY, 0, 0) == "", "trap for the owner test")
	TD._put(a, "militia", AD.Faction.PLAYER, BX - 4, BY)
	TD._run(d2, a, 1, 2)
	t.check(d2.trap_armed(BX - 4, BY) and _trap_hp(d2, BX - 4, BY) == full, "the owner's own unit leaves it alone")

func test_wd3_player_strike_back_pvp_gate(t) -> void:
	var r: Array = WB._duo(t, SEED_D3)
	if r.is_empty():
		return
	var s = r[0]
	var c1 = s.players[1].colony
	WB._rich(c1)
	var at: Vector2i = WB._free_run(s, c1, 1)
	if at.x < 0:
		t.check(false, "no free tile near player 1's home")
		return
	WB._apply_now(s, [WB._by(Commands.trap(0, at.x, at.y), 1)])
	var d = s.defences
	t.check(d.has_trap(at.x, at.y), "player 1's trap not placed")
	if not d.has_trap(at.x, at.y):
		return
	s.step()
	var a = s.army
	a.sim = s
	var f0 := AD.player_faction(0)
	var f1 := AD.player_faction(1)
	var tbl: PackedByteArray = d.hos.duplicate()
	tbl[f0 * AD.FACTION_MAX + f1] = 1
	tbl[f1 * AD.FACTION_MAX + f0] = 1
	d.set_hostility(tbl)
	s.relations.set_difficulty(Defs.Difficulty.HARD, s.tick)
	var full := Defences.TRAP_HP * AD.MILLI
	var v: int = a.spawn("militia", f0, at.x * AD.SUB + AD.SUB / 2, at.y * AD.SUB + AD.SUB / 2)
	# protected owner: pid 0 (protection already spent by its own attack) walks onto pid 1's trap
	var t0: int = s.tick
	s.relations.pvp_hit(0, 1, t0)
	t.check(s.relations.protected(1, t0) and not s.relations.protected(0, t0), "setup: only pid 1 protected")
	_rearm(d, at.x, at.y)
	a.now = t0
	d.tick(t0)
	t.check(not d.trap_armed(at.x, at.y) and a.hp[v] < a.hpmax[v], "the protected owner's trap fires (retaliation)")
	t.check(_trap_hp(d, at.x, at.y) == full, "H5c: a protected owner's trap took %d from the blow back"
		% (full - _trap_hp(d, at.x, at.y)))
	t.check(s.relations.protected(1, t0), "the owner's trap firing back keeps its protection")
	t.check(not d.damage_trap(at.x, at.y, 30 * AD.MILLI, f0, 5, t0) and _trap_hp(d, at.x, at.y) == full,
		"H5c: a direct player hit on a protected owner's trap takes zero")
	# protection over, Hard: the blow back lands
	var t1: int = t0 + Rel.PROTECTION_TICKS
	t.check(not s.relations.protected(1, t1), "pid 1's protection should be over")
	_rearm(d, at.x, at.y)
	a.now = t1
	d.tick(t1)
	t.check(not d.trap_armed(at.x, at.y) and _trap_hp(d, at.x, at.y) == full - _blow(a, v),
		"H5c: the blow back lands once protection is over (%d of %d)" % [_trap_hp(d, at.x, at.y), full])
	# offline shield: the trap does not fire and takes no hit
	var hp1: int = _trap_hp(d, at.x, at.y)
	a.sim = null
	WB._apply_now(s, [WB._by(Commands.player_offline(0, 1), -1)])
	a.sim = s
	var t2: int = t1 + Rel.OFFLINE_GRACE_TICKS + 1
	t.check(s.relations.shielded(1, t2), "pid 1 should be offline-shielded")
	_rearm(d, at.x, at.y)
	var vhp: int = a.hp[v]
	a.now = t2
	d.tick(t2)
	t.check(d.trap_armed(at.x, at.y) and a.hp[v] == vhp and _trap_hp(d, at.x, at.y) == hp1,
		"H5c: an offline-shielded owner's trap neither fires nor takes damage")
	t.check(not d.damage_trap(at.x, at.y, 30 * AD.MILLI, f0, 5, t2) and _trap_hp(d, at.x, at.y) == hp1,
		"H5c: a direct player hit on an offline-shielded owner's trap takes zero")
	a.sim = null

# --- Job 2 (H7b): bandits step around an armed trap ------------------------------------------------------------------

## One bandit thug marched from (BX, BY) to (BX + 4, BY + 4) for 300 ticks; returns x, y per tick. mode 0 = no
## defences bound, 1 = empty defences, 2 = one trap far off the line, 3 = a trap on the line at (BX + 2, BY + 2).
static func _march(mode: int) -> PackedInt32Array:
	var a = Core._arena(BX, BY)
	if mode > 0:
		var d := _arena_defences(a)
		a.defences = d
		if mode == 2:
			d.add_trap(BX - 10, BY - 10, 0, 0)
		elif mode == 3:
			d.add_trap(BX + 2, BY + 2, 0, 0)
	var sq: int = Core._squad_of(a, AD.Faction.BANDIT, "bandit_thug", 1, BX, BY, 1)
	a.set_order(sq, AD.Op.MOVE, BX + 4, BY + 4)
	var u: int = a.squads.members[sq][0]
	var out := PackedInt32Array()
	for i in 300:
		a.tick(null)
		out.append(a.x[u])
		out.append(a.y[u])
	return out

static func _visits(p: PackedInt32Array, tx: int, ty: int) -> bool:
	for i in range(0, p.size(), 2):
		if (p[i] >> 8) == tx and (p[i + 1] >> 8) == ty:
			return true
	return false

func test_wd3_bandit_steps_around_armed_trap(t) -> void:
	var p0 := _march(0)
	t.check(_visits(p0, BX + 2, BY + 2), "setup: the straight march crosses (BX + 2, BY + 2)")
	t.check(_march(1) == p0, "H7b: empty defences bound = the same march, tick for tick")
	t.check(_march(2) == p0, "H7b: a trap off the line = the same march, tick for tick")
	var p3 := _march(3)
	t.check(not _visits(p3, BX + 2, BY + 2), "H7b: the bandit never steps on the armed trap")
	var n := p3.size()
	var ex: int = (p3[n - 2] >> 8) - (BX + 4)
	var ey: int = (p3[n - 1] >> 8) - (BY + 4)
	t.check(maxi(absi(ex), absi(ey)) <= 1, "H7b: it still gets there (ends %d, %d off the goal)" % [ex, ey])
	# a sprung (disarmed) trap is not avoided
	var a = Core._arena(BX, BY)
	var d := _arena_defences(a)
	a.defences = d
	d.add_trap(BX + 2, BY + 2, 0, 0)
	d.r_armed[0] = 0
	var sq: int = Core._squad_of(a, AD.Faction.BANDIT, "bandit_thug", 1, BX, BY, 1)
	a.set_order(sq, AD.Op.MOVE, BX + 4, BY + 4)
	var u: int = a.squads.members[sq][0]
	var p4 := PackedInt32Array()
	for i in 300:
		a.tick(null)
		p4.append(a.x[u])
		p4.append(a.y[u])
	t.check(p4 == p0, "H7b: a sprung trap is walked over like open ground")

# --- Job 3 (H13): "No way out: add a gate." --------------------------------------------------------------------

const NO_WAY := "No way out: add a gate."

static func _put_hero(s, x: int, y: int) -> void:
	s.hero_x = posmod(x, Defs.WORLD_W) * Defs.SUB + Defs.SUB / 2
	s.hero_y = y * Defs.SUB + Defs.SUB / 2

static func _wall1(s, x: int, y: int, kind: String) -> void:
	var px := posmod(x, Defs.WORLD_W)
	WD2._apply_now(s, [Commands.wall(0, px, y, px, y, kind)])

static func _lock(s, x: int, y: int, on: bool) -> void:
	WD2._apply_now(s, [Commands.gate_lock(0, posmod(x, Defs.WORLD_W), y, on)])

static func _cuts(s, x: int, y: int) -> bool:
	return Defences.cuts(s._enc_walls(), posmod(x, Defs.WORLD_W), y, AD.player_faction(0), s.defences.hos,
		s._enc_blocked)

## Clears the view-only toasts (not saved, not hashed) so the next command's events stand alone.
static func _quiet(s) -> void:
	s.events.clear()
	s.event_to.clear()

## A pen round the hero (the seven RING palisades + a gate at LAST) with posts two tiles out east and west of it:
## a palisade at (hx + 2, hy) or a locked gate at (hx - 2, hy) then splits its ring (cuts) without closing anything
## off, so H13 floods. Open pen gate = no note; pen locked with the hero back inside (a respawn) = the note, once.
func test_wd3_no_way_out_note(t) -> void:
	var s = WD2._solo(SEED_D3)
	var b: Vector2i = WD2._free_block(s, s.colony, 9, 5)
	if b.x < 0:
		t.check(false, "no free 9 x 5 block")
		return
	var hx: int = posmod(b.x + 4, Defs.WORLD_W)
	var hy: int = b.y + 2
	var w = s.colony.walls
	var fac: int = AD.player_faction(0)
	var r := Defences.ENCLOSE_RADIUS
	var ex: int = posmod(hx + 2, Defs.WORLD_W)
	var gx: int = posmod(hx - 2, Defs.WORLD_W)
	var lx: int = posmod(hx + WD2.LAST.x, Defs.WORLD_W)
	var ly: int = hy + WD2.LAST.y
	_put_hero(s, hx, hy)
	_quiet(s)
	for o: Vector2i in WD2.RING:
		_wall1(s, hx + o.x, hy + o.y, "palisade")
	_wall1(s, lx, ly, "gate")
	_wall1(s, hx + 3, hy, "palisade")
	_wall1(s, hx - 3, hy, "palisade")
	var n := 0
	for o: Vector2i in WD2.RING + [WD2.LAST, Vector2i(3, 0), Vector2i(-3, 0)]:
		if w.piece_at(posmod(hx + o.x, Defs.WORLD_W), hy + o.y) >= 0:
			n += 1
	t.check(n == 10, "setup: the pen (seven palisades + a gate) and two posts are up (%d of 10)" % n)
	t.check(not s.events.has(NO_WAY), "H13: building the pen posts no note (%s)" % str(s.events))
	# open pen gate: a cutting wall piece and a cutting gate lock both go through without a note
	t.check(_cuts(s, ex, hy), "setup: a piece at (hx + 2, hy) splits its ring")
	_quiet(s)
	_wall1(s, ex, hy, "palisade")
	t.check(w.piece_at(ex, hy) >= 0, "the cutting palisade is placed")
	t.check(not s.events.has(NO_WAY), "H13: open pen gate, wall run: no note (%s)" % str(s.events))
	_wall1(s, gx, hy, "gate")
	_quiet(s)
	_lock(s, gx, hy, true)
	t.check(w.is_locked(gx, hy) and _cuts(s, gx, hy), "setup: the east-west gate locks and splits its ring")
	t.check(not s.events.has(NO_WAY), "H13: open pen gate, gate lock: no note (%s)" % str(s.events))
	_lock(s, gx, hy, false)
	# the hero steps out, the pen gate locks (nothing inside), the hero respawns inside
	_put_hero(s, hx, hy - 2)
	_quiet(s)
	_lock(s, lx, ly, true)
	t.check(w.is_locked(lx, ly), "setup: the empty pen locks")
	t.check(not s.events.has(NO_WAY), "H13: an empty locked pen: no note (%s)" % str(s.events))
	_put_hero(s, hx, hy)
	t.check(Defences.enclosed(s._enc_walls(), hx, hy, fac, s.defences.hos, r, s._enc_blocked),
		"setup: the hero is walled in")
	t.check(not Defences.enclosed(null, hx, hy, fac, s.defences.hos, r, s._enc_terrain),
		"setup: not by terrain alone")
	# gateless: the same lock and the same wall piece now post the note, once each
	_quiet(s)
	_lock(s, gx, hy, true)
	t.check(w.is_locked(gx, hy), "H13: the lock still goes through (the hero was shut in already, not newly)")
	t.check(s.events == [NO_WAY], "H13: gate lock next to a gateless pen: one note (%s)" % str(s.events))
	WD2._apply_now(s, [Commands.wall_remove(0, ex, hy)])
	t.check(w.piece_at(ex, hy) < 0, "setup: the east post comes down")
	_quiet(s)
	_wall1(s, ex, hy, "palisade")
	t.check(w.piece_at(ex, hy) >= 0, "H13: the wall still goes up")
	t.check(s.events == [NO_WAY], "H13: wall run next to a gateless pen: one note (%s)" % str(s.events))
	# a gate fixes it: pen gate open again, the same lock is quiet
	_lock(s, lx, ly, false)
	_lock(s, gx, hy, false)
	_quiet(s)
	_lock(s, gx, hy, true)
	t.check(w.is_locked(gx, hy), "the lock goes through")
	t.check(not s.events.has(NO_WAY), "H13: pen gate open again: no note (%s)" % str(s.events))
