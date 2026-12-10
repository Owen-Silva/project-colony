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
