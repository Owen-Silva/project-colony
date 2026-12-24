extends RefCounted
## Nine small war faults found by two readers before the release (lane war-fix), one test each.

const Defs = preload("res://sim/defs.gd")
const AD = preload("res://sim/army/army_defs.gd")
const CD = preload("res://sim/civs/civ_defs.gd")
const TF = preload("res://tests/test_town_fight.gd")
const TownFight = preload("res://sim/civs/town_fight.gd")
const Raids = preload("res://sim/army/raids.gd")
const Commands = preload("res://sim/commands.gd")
const TW = preload("res://tests/test_civ_war.gd")
const TSea = preload("res://tests/test_civ_landing.gd")
const Landing = preload("res://sim/civs/civ_landing.gd")
const TD = preload("res://tests/test_deals.gd")
const TDip = preload("res://tests/test_civ_diplo.gd")
const WB = preload("res://tests/test_army_wire_b.gd")
const DAY := Defs.DAY_TICKS

## The first tile of a house of the town where one can stand while there is no fight.
static func _house(s, lay: Dictionary) -> Vector2i:
	for h in lay.buildings:
		var sz: Vector2i = CD.ROLE_SIZE[h[0]]
		if sz.x > 1 and sz.y > 1 and s.world.passable(posmod(int(h[1]), Defs.WORLD_W), int(h[2])):
			return Vector2i(posmod(int(h[1]), Defs.WORLD_W), int(h[2]))
	return Vector2i(-1, -1)

# --- 1. Who is down or on a craft holds no tile ----------------------------------------------------

func test_down_where_a_house_comes_up(t) -> void:
	var w := TF._siege(t)
	var s = w[0]
	if s == null:
		return
	var sid: int = w[2]
	var h := _house(s, s.civs.layout(sid))
	t.check(h.x >= 0, "a house to lie in")
	var sq: int = TF._troops(s, 6, h.x, h.y)[0]
	var u: int = s.army.squads.members[sq][0]
	s.army._down(u, -1)
	TF._steps(s, 30 - s.tick % 30 + 1)
	t.check(s.town_fight.fighting(sid) and s.army.state[u] == AD.St.DOWNED, "a fight, and he is still down")
	t.check(TF._tile(s, u) != Defs.tkey(h.x, h.y), "he does not lie under the house")
	var b = TF._copy(s)
	t.check(b.army.occ == s.army.occ, "a loaded game sees the same tiles taken")
	TF._steps(s, 1800)
	TF._steps(b, 1800)
	t.check(b.state_hash() == s.state_hash(), "a minute later both are the same")
	t.check(b.army.occ == s.army.occ and TF._copy(s).army.occ == s.army.occ, "and so are the tiles taken")

func test_rider_where_a_house_comes_up(t) -> void:
	var w := TF._siege(t)
	var s = w[0]
	if s == null:
		return
	var sid: int = w[2]
	var h := _house(s, s.civs.layout(sid))
	var mine := TF._troops(s, 2, w[3], w[4])
	TF._steps(s, 30 - s.tick % 30 + 1)
	t.check(s.town_fight.fighting(sid), "a fight")
	var a = s.army
	var m: Array = Array(a.squads.members[mine[0]])
	var u: int = m[0]
	a._occ_dec(a.tk[u], a.faction[u])            # as board() takes him off the map
	a.spatial.remove(u)
	a.ships.riding[u] = m[1]
	a._ride = true
	a.x[u] = h.x * AD.SUB + AD.SUB / 2
	a.y[u] = h.y * AD.SUB + AD.SUB / 2
	a.tk[u] = Defs.tkey(h.x, h.y)
	var before: Dictionary = a.occ.duplicate()
	s.town_fight.solid._push_out(s, sid)
	t.check(a.occ == before and TF._tile(s, u) == Defs.tkey(h.x, h.y), "a rider over a house stays with his craft and takes no tile")

# --- 2. A player who is away, or shielded, is out of it on both sides ---------------------------------

## A second player who is at war with the civ too; the shield of his first days is over.
static func _second(t, s, cid: int) -> bool:
	var pl = s.add_player("Sam", "Free Folk", 1)
	t.check(pl != null, "a second player")
	if pl == null:
		return false
	pl.trade.meet(s, cid, "test")
	s.tick += 2 * Raids.PROTECTION_TICKS
	s.tick = s.tick / 30 * 30
	s.civs.advance_to(s.tick, s.colony)
	for p in s.players:
		s.raids.set_colony(p.pid, p.colony.home.x, p.colony.home.y, 100, 0, 0, false)
	TF._war(s, cid, 1)
	t.check(s.diplo.war(AD.player_faction(1), AD.Faction.CIV_FIRST + cid), "he is at war as well")
	return true

static func _hp(s, squads: Array) -> int:
	var n := 0
	for sq in squads:
		if s.army.squads.is_live(sq):
			for u in s.army.squads.members[sq]:
				n += int(s.army.hp[u])
	return n

## Soldiers of the civ beside (x, y), on their own, as a host on the way is.
static func _host(s, cid: int, x: int, y: int) -> int:
	var f: int = AD.Faction.CIV_FIRST + cid
	var sq: int = s.army.squads.create(f)
	for i in 6:
		s.army.spawn("guard", f, posmod(x, Defs.WORLD_W) * AD.SUB + AD.SUB / 2, (y + i) * AD.SUB + AD.SUB / 2, sq)
	return sq

func test_away_on_open_ground(t) -> void:
	var w := TF._siege(t)
	var s = w[0]
	if s == null or not _second(t, s, w[1]):
		return
	var x: int = w[3] + 60   # (too far from the town for a fight there)
	var mine := TF._troops(s, 6, x, w[4], 1)
	s.set_present(1, false)
	TF._steps(s, 1)
	var them := _host(s, w[1], x + 3, w[4])
	var a := _hp(s, mine)
	var c := _hp(s, [them])
	var b = TF._copy(s)
	TF._steps(s, 300)
	t.check(_hp(s, mine) == a and _hp(s, [them]) == c, "he is away: nobody is hurt (%d of %d, %d of %d)" % [_hp(s, mine), a, _hp(s, [them]), c])
	TF._steps(b, 300)
	t.check(b.state_hash() == s.state_hash(), "a loaded game goes on the same")
	s.set_present(1, true)
	s.raids.set_colony(1, s.players[1].colony.home.x, s.players[1].colony.home.y, 100, 0, 0, false)
	b = TF._copy(s)
	TF._steps(s, 300)
	TF._steps(b, 300)
	t.check(_hp(s, mine) < a or _hp(s, [them]) < c, "he is back: they fight")
	t.check(b.state_hash() == s.state_hash(), "and so do they in a loaded game")

## Steps until n of these squads stand and strike. Returns how many do.
static func _at_it(s, squads: Array, n: int) -> int:
	var a = s.army
	var k := 0
	for i in 900:
		k = 0
		for sq in squads:
			for u in a.squads.members[sq]:
				k += int(a.state[u] == AD.St.FIGHT and a.target[u] != -1 and a.stand[u] == 1)
		if k >= n:
			break
		s.step()
	return k

## n ticks in which nobody of these squads strikes, though every blow is due; after them nobody has anybody before him.
static func _still(t, s, squads: Array, n: int, what: String) -> void:
	var a = s.army
	var men: Array = []
	for sq in squads:
		men.append_array(Array(a.squads.members[sq]))
	for u in men:
		a.ready[u] = 0
	var was: PackedInt32Array = a.fired.duplicate()
	var hp := {}
	for u in men:
		if a.state[u] != AD.St.DOWNED:     # (who is down may bleed)
			hp[u] = int(a.hp[u])
	for i in n:
		s.step()
		for u in men:
			if a.state[u] != AD.St.FREE and a.fired[u] != was[u]:
				t.check(false, "%s: a blow in tick %d after it, by %s" % [what, i + 1, _man(a, u)])
				return
			if hp.has(u) and int(a.hp[u]) < hp[u]:
				t.check(false, "%s: hurt in tick %d after it (%d of %d), %s" % [what, i + 1, a.hp[u], hp[u], _man(a, u)])
				return
	for u in men:
		if a.state[u] != AD.St.FREE and a.state[u] != AD.St.DOWNED and (a.target[u] != -1 or a.brk[u] >= 0):
			t.check(false, "%s: after %d ticks still at it: %s" % [what, n, _man(a, u)])
			return

static func _man(a, u: int) -> String:
	return "unit %d of faction %d (state %d, lod %d, target %d, stand %d, brk %d)" % [u, a.faction[u], a.state[u], a.lod[u], a.target[u], a.stand[u], a.brk[u]]

## He leaves in the middle of a fight: not one blow more, though everybody is still at somebody's throat. Hot rows act
## on every tick and think on every 8th. Warm ones think before each act, so theirs is only a target still to be let go:
## that takes their next turn, at most WARM_K ticks.
func test_away_in_the_middle_of_a_fight(t) -> void:
	for lod in [AD.Lod.HOT, AD.Lod.WARM]:
		var what: String = "hot" if lod == AD.Lod.HOT else "warm"
		var w := TF._siege(t)
		var s = w[0]
		if s == null or not _second(t, s, w[1]):
			return
		var a = s.army
		a.lod_force = lod
		var x: int = w[3] + 60
		var mine := TF._troops(s, 6, x, w[4], 1)
		var them := _host(s, w[1], x + 3, w[4])
		a.squads.stance[them] = AD.Stance.AGGRESSIVE
		var all: Array = mine + [them]
		var busy := _at_it(s, all, 4)
		t.check(busy >= 4, "%s: %d stand and strike" % [what, busy])
		WB._apply_now(s, [WB._by(Commands.player_offline(0, 1), -1)])
		t.check(not s.raids.colony_shielded(1, s.tick), what + ": no shield yet: he has only just left")
		_still(t, s, all, 10 if lod == AD.Lod.HOT else AD.WARM_K + 1, what)

## A place at (x, y) or near it with dry open ground all round for a hero and _host() two tiles east of him; x -1 = none.
static func _dry(s, x: int, y: int) -> Vector2i:
	for r in range(0, 61, 3):
		for dy in range(-r, r + 1, 3):
			for dx in range(0, r + 1, 3):      # (never nearer to the town, which lies west)
				if maxi(dx, absi(dy)) == r and _wet_or_shut(s, x + dx, y + dy) == 0:
					return Vector2i(posmod(x + dx, Defs.WORLD_W), y + dy)
	return Vector2i(-1, -1)

## How many tiles round such a place nobody can stand on (water, mountain, ice, something built).
static func _wet_or_shut(s, x: int, y: int) -> int:
	var n := 0
	for j in range(-2, 8):
		for i in range(-2, 6):
			n += int(not s.world.passable(posmod(x + i, Defs.WORLD_W), y + j))
	return n

## One line on player 1's hero and the first three soldiers who should go for him.
static func _at_hero(s, sq: int) -> String:
	var a = s.army
	var h = s.players[1].hero
	var m: Array = Array(a.squads.members[sq])
	var f: int = a.faction[m[0]] if not m.is_empty() else 0
	var o := "hero hp %d down %d guard %d at %d, %d, hostile %d, shield %s" % [h.hp, h.down, h.guard, h.x / AD.SUB, h.y / AD.SUB,
		a.HOS[f * AD.FACTION_MAX + AD.player_faction(1)], s.raids.colony_shielded(1, s.tick)]
	for u in m.slice(0, 3):
		o += "; %d: state %d target %d stand %d, %d, %d off" % [u, a.state[u], a.target[u], a.stand[u],
			Defs.wrap_delta_sub(h.x, a.x[u]), h.y - a.y[u]]
	return o

## The same for the player himself, when a shield comes up while they are at him. He must stand on dry ground with a dry
## way to him: soldiers let go of whoever they would have to swim to, and a hero in the water drowns and wakes at home.
func test_shield_while_they_are_at_the_hero(t) -> void:
	var w := TF._siege(t)
	var s = w[0]
	if s == null or not _second(t, s, w[1]):
		return
	var a = s.army
	a.lod_force = AD.Lod.HOT
	var at := _dry(s, w[3] + 60, w[4])
	var place := "he is put at %d, %d; at %d, %d there is %s, %d tiles round it are shut" % [at.x, at.y, posmod(w[3] + 60, Defs.WORLD_W), w[4],
		Defs.TERRAIN_NAMES[s.world.tile(w[3] + 60, w[4])], _wet_or_shut(s, w[3] + 60, w[4])]
	t.check(at.x >= 0, "a dry place for him (%s)" % place)
	if at.x < 0:
		return
	var h = s.players[1].hero
	h.x = at.x * AD.SUB + AD.SUB / 2
	h.y = at.y * AD.SUB + AD.SUB / 2
	h.guard = 0
	TF._troops(s, 1, at.x, at.y + 40, 1)     # (soldiers look round only while an enemy has soldiers somewhere)
	var them := _host(s, w[1], at.x + 2, at.y)
	a.squads.stance[them] = AD.Stance.AGGRESSIVE
	var trace := ""
	var at_him := 0
	for i in 900:
		at_him = 0
		for u in a.squads.members[them]:
			at_him += int(a.state[u] == AD.St.FIGHT and a.target[u] == -3 and a.stand[u] == 1)     # (-2 - his number)
		if at_him >= 2:
			break
		if i <= 60 and i % 10 == 0:
			trace += "\n    tick %d: %s" % [i, _at_hero(s, them)]
		s.step()
	t.check(at_him >= 2 and h.down == 0, "%d stand and strike at him (%s)%s\n    now: %s" % [at_him, place, trace, _at_hero(s, them)])
	if at_him < 2 or h.down != 0:
		return     # (what follows would prove nothing)
	var hurt: Array = Array(a.hero_frac_mp)
	s.raids.reprotect(1, s.tick)
	_still(t, s, [them], 10, "shielded, %d were at him (%s)" % [at_him, place])
	t.check(s.players[1].present and h.down == 0 and Array(a.hero_frac_mp) == hurt, "not a blow at him (%s, before %s)" % [a.hero_frac_mp, hurt])

## Raiders who are on the map already turn round when his shield comes up, and take nothing. (Not when he drops out:
## away-fix 10, test_civ_war.gd test_war_quick_leave_stops_nothing.)
func test_away_with_raiders_at_the_stores(t) -> void:
	var w := TW._here(t)
	var s = w[0]
	if s == null or TW._state(s, w[1]) != TW.St.HERE:
		return
	var r: Dictionary = s.civ_war.rows[w[1]]
	s.colony.stock[0] = maxi(int(s.colony.stock[0]), 60)
	var u: int = s.civ_war._units(s, r)[0]
	r.aim = s.civ_war.Aim.RAID
	r.tx = s.army.x[u] / AD.SUB        # they are there
	r.ty = s.army.y[u] / AD.SUB
	WB._apply_now(s, [WB._by(Commands.player_offline(0, 0), -1)])
	t.check(not s.raids.colony_shielded(0, s.tick), "no shield yet: he has only just left")
	s.raids.past_grace(0, s.tick)
	_turned(t, s, w[1])
	t.check(r.loot.is_empty() and TW._news(s, "are leaving with nothing") == 1, "with nothing (%s)" % [r.loot])
	TF._steps(s, 60)     # (they stand where they came in: the next pass takes them off the map)
	t.check(r.loot.is_empty() and TW._state(s, w[1]) != TW.St.HERE, "nor do they take anything on the way (state %d, %s)" % [TW._state(s, w[1]), r.loot])

## Steps to the first pass that changes what the host does (one comes every 30 ticks): it leaves.
static func _turned(t, s, cid: int) -> void:
	var from: int = s.tick
	while TW._state(s, cid) == TW.St.HERE and s.tick < from + 31:
		s.step()
	t.check(TW._state(s, cid) == TW.St.LEAVE, "they leave (state %d after %d ticks, phase %d)" % [TW._state(s, cid), s.tick - from, TSea._ph(s, cid)])

## The same for the ones still on the water.
func test_away_with_a_fleet_coming_in(t) -> void:
	var w := TSea._island(t)
	var s = w[0]
	if s == null:
		return
	TW._anger(s, w[1])
	t.check(TW._go(t, s, s.tick + 16 * DAY, w[1], TW.St.HERE), "a fleet comes in (state %d)" % TW._state(s, w[1]))
	if TSea._ph(s, w[1]) != Landing.Ph.IN:
		t.check(false, "still on the water (phase %d)" % TSea._ph(s, w[1]))
		return
	var r: Dictionary = s.civ_war.rows[w[1]]
	WB._apply_now(s, [WB._by(Commands.player_offline(0, 0), -1)])
	t.check(not s.raids.colony_shielded(0, s.tick), "no shield yet: he has only just left")
	var b = TF._copy(s)
	b.raids._next_event = s.raids._next_event
	b.players[0].present = false     # (a world that was never hosted does not save it)
	TF._steps(b, 31)
	t.check(not b.players[0].present and not b.raids.colony_shielded(0, b.tick), "the copy: he is away, no shield")
	t.check(TW._state(b, w[1]) == TW.St.HERE and TSea._ph(b, w[1]) != Landing.Ph.OUT, "away-fix 10: a dropped line turns no fleet (state %d, phase %d)" % [TW._state(b, w[1]), TSea._ph(b, w[1])])
	s.raids.past_grace(0, s.tick)
	_turned(t, s, w[1])
	t.check(TSea._ph(s, w[1]) == Landing.Ph.OUT and TW._news(s, "have turned round.") == 1, "it turns round and says so (phase %d)" % TSea._ph(s, w[1]))
	for i in 600:
		if TW._state(s, w[1]) != TW.St.LEAVE:
			break
		var ashore: int = s.civ_war.sea._afoot(s, r).size()
		if ashore > 0:
			t.check(false, "%d ashore %d ticks after it turned round (phase %d)" % [ashore, i, TSea._ph(s, w[1])])
			return
		s.step()
	t.check(TW._state(s, w[1]) == TW.St.HOME, "and is on its way home (state %d, phase %d)" % [TW._state(s, w[1]), TSea._ph(s, w[1])])

## A loaded copy that has the same shields and the same army tables. (The bandits stay switched off in it, as in the
## test world: a load works out their next day by itself.)
static func _load(t, s, what: String):
	var b = TF._copy(s)
	b.raids._next_event = s.raids._next_event
	for p in s.players:
		t.check(b.raids.colony_shielded(p.pid, b.tick) == s.raids.colony_shielded(p.pid, s.tick), "%s: the shield of %d is loaded" % [what, p.pid])
		if p.present:   # (when it ends)
			for k in [Raids.K_PROT_FROM, Raids.K_BACK_UNTIL]:
				var o: int = p.pid * Raids.K_N + k
				t.check(b.raids.cols[o] == s.raids.cols[o], "%s: shield field %d of %d is %d, saved %d" % [what, k, p.pid, b.raids.cols[o], s.raids.cols[o]])
	t.check(b.army.HOS == s.army.HOS and b.army.HOSM == s.army.HOSM, what + ": the same enemies")
	return b

## Both go n ticks. Says at which tick they part and in which parts of the state.
static func _both(t, s, b, n: int, what: String) -> bool:
	for i in n:
		s.step()
		b.step()
		if (i % 10 == 9 or i == n - 1) and b.state_hash() != s.state_hash():
			var x: Array = s.state_array()
			var y: Array = b.state_array()
			var parts: Array = []
			for k in mini(x.size(), y.size()):
				if hash(x[k]) != hash(y[k]):
					parts.append(k)
			t.check(false, "%s: apart at tick %d in parts %s (of %d and %d)" % [what, s.tick, parts, x.size(), y.size()])
			return false
	return true

## The same under a shield, which ends by itself: the war goes on without a new word from anybody. The shield is the
## one a defeated colony gets (reprotect), so it is in the save.
func test_shielded_on_open_ground(t) -> void:
	var w := TF._siege(t)
	var s = w[0]
	if s == null:
		return
	s.raids.reprotect(0, s.tick + 302 - Raids.PROTECTION_TICKS)   # (it ends in 302 ticks)
	_under_a_shield(t, s, w, 0, 302)

## A friend's new colony has its shield from the day it landed, which a load works out from that day.
func test_new_colony_on_open_ground(t) -> void:
	var w := TF._siege(t)
	var s = w[0]
	if s == null:
		return
	var pl = s.add_player("Sam", "Free Folk", 1)
	t.check(pl != null, "a second player")
	if pl == null:
		return
	pl.trade.meet(s, w[1], "test")
	TF._war(s, w[1], 1)
	var end: int = pl.joined + Raids.PROTECTION_TICKS
	t.check(s.tick < end - 302, "at war before the shield ends (%d, %d)" % [s.tick, end])
	s.tick = end - 302
	s.civs.advance_to(s.tick, s.colony)
	_under_a_shield(t, s, w, 1, 302)

## Player pid is at war and his shield ends in `left` ticks.
func _under_a_shield(t, s, w: Array, pid: int, left: int) -> void:
	var x: int = w[3] + 60
	var mine := TF._troops(s, 6, x, w[4], pid)
	TF._steps(s, 1)
	var them := _host(s, w[1], x + 3, w[4])
	var a := _hp(s, mine)
	var c := _hp(s, [them])
	var b = _load(t, s, "under the shield")
	if not _both(t, s, b, left - 2, "under the shield"):
		return
	t.check(s.raids.colony_shielded(pid, s.tick) and s.diplo.wars_of(s.diplo.wars, pid) != 0, "at war, the last tick of the shield")
	t.check(_hp(s, mine) == a and _hp(s, [them]) == c, "nobody is hurt (%d of %d, %d of %d)" % [_hp(s, mine), a, _hp(s, [them]), c])
	_both(t, s, b, 300, "after the shield")
	t.check(not s.raids.colony_shielded(pid, s.tick) and (_hp(s, mine) < a or _hp(s, [them]) < c), "the shield is over: they fight")

## A server with one colony: its player was away and comes back, and is left alone for two more minutes. Whoever loads
## the world while he is away or just back knows that too.
func test_back_on_a_server_with_one_colony(t) -> void:
	var w := TF._siege(t)
	var s = w[0]
	if s == null:
		return
	var x: int = w[3] + 60
	WB._apply_now(s, [WB._by(Commands.player_names(0, 0, "Ann", "Hill Folk", 0), -1)])   # (as a server's start does)
	WB._apply_now(s, [WB._by(Commands.player_offline(0, 0), -1)])
	s.tick += Raids.OFFLINE_GRACE_TICKS + 30
	s.civs.advance_to(s.tick, s.colony)
	var mine := TF._troops(s, 6, x, w[4])
	TF._steps(s, 1)
	var them := _host(s, w[1], x + 3, w[4])
	var a := _hp(s, mine)
	var c := _hp(s, [them])
	t.check(s.raids.colony_shielded(0, s.tick), "he is away: shielded")
	var b = _load(t, s, "away")
	for g in [s, b]:
		WB._apply_now(g, [WB._by(Commands.player_online(0, 0), -1)])
	t.check(s.raids.colony_shielded(0, s.tick) and b.raids.colony_shielded(0, b.tick), "he is back: still shielded, in the loaded game too")
	if not _both(t, s, b, 60, "back"):
		return
	b = _load(t, s, "just back")
	if not _both(t, s, b, 60, "just back"):
		return
	t.check(_hp(s, mine) == a and _hp(s, [them]) == c, "nobody is hurt (%d of %d, %d of %d)" % [_hp(s, mine), a, _hp(s, [them]), c])
	for g in [s, b]:
		g.tick += Raids.RETURN_WINDOW_TICKS - 150
		g.civs.advance_to(g.tick, g.colony)
	_both(t, s, b, 330, "after the two minutes")
	t.check(not s.raids.colony_shielded(0, s.tick) and (_hp(s, mine) < a or _hp(s, [them]) < c), "the shield is over: they fight")

func test_away_in_a_siege(t) -> void:
	var w := TF._siege(t)
	var s = w[0]
	if s == null or not _second(t, s, w[1]):
		return
	var sid: int = w[2]
	TF._troops(s, 24, w[3], w[4])
	TF._steps(s, 30)
	t.check(s.town_fight.fighting(sid) and not s.town_fight.rows[sid].squads.is_empty(), "player 0 keeps a fight open")
	s.set_present(1, false)
	TF._steps(s, 1)
	var g: int = s.army.squads.members[s.town_fight.rows[sid].squads[0]][0]
	var his := TF._troops(s, 6, s.army.x[g] / AD.SUB, s.army.y[g] / AD.SUB, 1)
	var a := _hp(s, his)
	var shot := 0
	for i in 600:
		s.step()
		for sq in his:
			for u in s.army.squads.members[sq]:
				var v: int = s.army.target[u]
				shot += int(v >= 0 and s.army.faction[v] == AD.Faction.CIV_FIRST + w[1])
	t.check(s.town_fight.fighting(sid), "the fight goes on")
	t.check(shot == 0 and _hp(s, his) == a, "the soldiers of the one who is away stand in it unhurt (%d of %d) and aim at nobody (%d)" % [_hp(s, his), a, shot])

# --- 3. Only people on their feet keep a fight open -----------------------------------------------------

func test_all_down_is_no_fight(t) -> void:
	var w := TF._siege(t)
	var s = w[0]
	if s == null:
		return
	var sid: int = w[2]
	var mine := TF._troops(s, 6, w[3], w[4])
	TF._steps(s, 30)
	t.check(s.town_fight.fighting(sid) and s.town_fight._foes(s).size() == 1, "a squad before the town: a fight")
	var m: Array = Array(s.army.squads.members[mine[0]])
	var ld: int = s.army.squads.leader[mine[0]]
	var last: int = m[-1] if m[-1] != ld else m[0]
	for u in m:
		if u != last:
			s.army._down(u, -1)
	var f: Array = s.town_fight._foes(s)
	t.check(f.size() == 1 and f[0][1] == s.army.x[last] / AD.SUB and f[0][2] == s.army.y[last] / AD.SUB,
		"one still stands: the squad counts, at his tile (%s)" % [f])
	s.army._down(last, -1)
	t.check(s.army.squads.size(mine[0]) == 6 and s.town_fight._foes(s).is_empty(), "all of them down: nobody is there")
	for i in (TownFight.LEAVE_TICKS + 90) / 30:
		for u in m:                      # (nobody bleeds out or is helped up meanwhile)
			if s.army.is_live(u):
				s.army.down_t[u] = s.tick
		TF._steps(s, 30)
	t.check(not s.town_fight.fighting(sid), "and the fight is over")

# --- 4. Out of a town, with a mountain behind the exit -------------------------------------------------

## A ridge 7 tiles wide on open grass, one tile past x = edge.
static func _ridge(s, edge: int, y: int) -> void:
	for dx in range(-5, 60):
		for dy in range(-14, 15):
			s.world.set_tile(posmod(edge + dx, Defs.WORLD_W), y + dy,
				Defs.Terrain.MOUNTAIN if dx == 1 and absi(dy) <= 3 else Defs.Terrain.GRASS)

## Six men just before the ridge are sent `far` tiles past x = edge and `down` tiles south. A minute later: how many are past it.
static func _walk(s, edge: int, y: int, far: int, down: int, what: String) -> int:
	var a = s.army
	var sq: int = TF._troops(s, 6, posmod(edge - 3, Defs.WORLD_W), y)[0]
	var men: Array = Array(a.squads.members[sq])
	s.enqueue(Commands.army_order(s.tick, [sq], "move", posmod(edge + far, Defs.WORLD_W), y + down))
	var out := 0
	for i in 60:
		TF._steps(s, 30)
		out = 0
		for u in men:
			out += int(a.is_live(u) and Defs.wrap_dx(a.x[u] / AD.SUB, edge) > 3)
		if out == 6:
			break
	for u in men:                        # (tiles from the edge, where he is and where he walks to)
		print("SAY RIDGE %s: man %d at (%d, %d) to (%d, %d), stuck %d, state %d, alive %s, order %d" % [what, u,
			Defs.wrap_dx(a.x[u] / AD.SUB, edge), a.y[u] / AD.SUB - y, Defs.wrap_dx(a.gx[u] / AD.SUB, edge), a.gy[u] / AD.SUB - y,
			a.stuck[u], a.state[u], a.is_live(u), a.squads.op[sq]])
	return out

## Soldiers east of the houses, still on the map a town steers by, leave for a place off it. Right behind the edge stands a
## ridge. They must get on as well as the same men with the same order do where there is no fight. (Soldiers in the open find no
## way round a mountain that lies square across their line, so "all six" is asked only for a line that slips past it.)
static func _leave(t, far: int, down: int, what: String) -> void:
	var w := TF._siege(t)
	var s = w[0]
	if s == null:
		return
	var sid: int = w[2]
	TF._troops(s, 12, w[3], w[4])
	TF._steps(s, 30)
	t.check(s.town_fight.fighting(sid), "a fight")
	TF._defenders_gone(s, sid)
	var b: Dictionary = s.town_fight.solid.boxes[sid]
	var edge := int(b.x0) + int(b.w) - 1
	var y: int = int(b.y0) + int(b.h) / 2
	var c = TW._world(t)[0]              # the same land in peace: nobody steers them
	c.tick = s.tick
	c.civs.advance_to(c.tick, c.colony)
	_ridge(c, edge, y)
	var open := _walk(c, edge, y, far, down, what + ", open ground")
	t.check(c.town_fight == null or not c.town_fight.fighting(sid), "no fight there")
	_ridge(s, edge, y)
	var out := _walk(s, edge, y, far, down, what + ", siege")
	t.check(out > 0 and out >= open, "%s: as many get past as on open ground (%d, %d)" % [what, out, open])
	if down != 0:
		t.check(out == 6, "%s: all six are past the ridge (%d)" % [what, out])

func test_out_past_a_ridge_to_the_ships(t) -> void:
	_leave(t, 14, 0, "to the ships")

func test_out_past_a_ridge_home(t) -> void:
	_leave(t, 50, 0, "home")

func test_out_past_a_ridge_aslant(t) -> void:
	_leave(t, 14, 12, "aslant")

# --- 5. Who waits on the beach waits for the craft that is still coming ---------------------------------

func test_the_last_craft_is_still_coming(t) -> void:
	var w := TSea._island(t)
	var s = w[0]
	if s == null:
		return
	var cid: int = w[1]
	var c = s.civs.life.civ[cid]
	c.ad = 400000                        # (200 grown people send 12 men at most here: one craft)
	c.food *= 3
	TW._anger(s, cid)
	t.check(TW._go(t, s, s.tick + 16 * DAY, cid, TW.St.HERE), "a host has landed or is on its way (state %d)" % TW._state(s, cid))
	if TW._state(s, cid) != TW.St.HERE:
		return
	var a = s.army
	var boats := TSea._boats(s, cid)
	print("SAY CRAFT %d soldiers, %d squads, %d craft with %s aboard" % [s.civ_war.rows[cid].soldiers,
		s.civ_war.rows[cid].squads.size(), boats.size(), boats.map(func(u): return a.held_places(u))])
	t.check(boats.size() >= 2, "two craft or more (%d)" % boats.size())
	if boats.size() < 2:
		return
	var first: int = boats[0]
	var last: int = boats[-1]
	for u in boats:                      # only the first and the last, and the last one half empty
		if u != first and u != last:
			a._die(u, -1, "shot")
	for u in Array(a.ships.cargo[last]).slice(0, maxi(0, a.held_places(last) - 6)):
		a.kill(u)
	var brought: int = a.held_places(last)
	for i in 24000:                      # the last one is slow
		if not a.ships.cargo.has(first):
			break
		if i < 300 and i % 30 == 0:
			a.set_order(a.squad[last], AD.Op.HOLD, a.x[last] / AD.SUB, a.y[last] / AD.SUB)
		s.step()
	t.check(a.is_live(last) and a.ships.route.has(last) and a.ships.cargo.has(last) and not a.ships.cargo.has(first),
		"one has landed, one is under way")
	a._die(first, -1, "shot")
	s.civ_war.on_peace(cid, 0)
	var ashore: int = s.civ_war.sea._afoot(s, s.civ_war.rows[cid]).size()
	t.check(ashore > 0, "men on the beach (%d)" % ashore)
	var fetched := false
	for i in 6000:
		if not s.civ_war.rows.has(cid) or TSea._ph(s, cid) == Landing.Ph.OUT:
			break
		s.step()
		if a.is_live(last) and a.ships.route.has(last) and a.ships.cargo.has(last) and TSea._ph(s, cid) == Landing.Ph.BOARD:
			var n: int = s.civ_war.sea._afoot(s, s.civ_war.rows[cid]).size()
			if n < ashore:
				t.check(false, "taken off the beach with a craft on its way (%d of %d left)" % [n, ashore])
				return
			fetched = true
	t.check(fetched, "they waited for it")
	t.check(a.is_live(last) and a.held_places(last) > brought, "and it takes more home than it brought (%d)" % (a.held_places(last) if a.is_live(last) else 0))

# --- 6. A town's guards do not obey the host in the field -----------------------------------------------

func test_a_guard_with_an_old_number_stays(t) -> void:
	var w := TF._siege(t)
	var s = w[0]
	if s == null:
		return
	var cid: int = w[1]
	var sid: int = w[2]
	TF._troops(s, 24, w[3], w[4])
	TF._steps(s, 30)
	t.check(s.town_fight.fighting(sid) and not s.town_fight.rows[sid].squads.is_empty(), "a garrison")
	if s.town_fight.rows[sid].squads.is_empty():
		return
	var g: int = s.town_fight.rows[sid].squads[0]
	var h := _host(s, cid, w[3] + 60, w[4])
	var S = s.army.squads
	var was := [S.op[g], S.ox[g], S.oy[g]]
	s.civ_war._orders(s, {"cid": cid, "squads": [g, h]}, AD.Op.RETREAT, posmod(w[3] + 90, Defs.WORLD_W), w[4])
	t.check([S.op[g], S.ox[g], S.oy[g]] == was, "the guards keep their own orders (%s, was %s)" % [[S.op[g], S.ox[g], S.oy[g]], was])
	t.check(S.op[h] == AD.Op.RETREAT, "the host goes home")

# --- 7. An offer that ends in this tick can not be answered in it ---------------------------------------

func test_a_deal_in_its_last_tick(t) -> void:
	for late in [false, true]:
		var s = TD._stocked(t, 707)
		if s == null:
			return
		var id := TD._offer(s)
		TD._walk_all(s)
		TD._home_all(s)
		TD._adv(s, int(s.deals.deal(id).until) - (0 if late else 1))
		t.check(TD._st(s, id) == "waiting", "the offer is there")
		if not late:
			TD._accept(s, 1, id, 0)
			t.check(TD._st(s, id) == "agreed", "a tick before the end it counts (%s)" % TD._st(s, id))
			continue
		TD._refused(t, s, 1, Commands.deal_accept(s.tick, id, TD.TL._route_for(s, 1, 0)), "That offer has run out.", "accept")
		TD._refused(t, s, 1, Commands.deal_decline(s.tick, id), "That offer has run out.", "decline")
		TD._refused(t, s, 0, Commands.deal_withdraw(s.tick, id), "That offer has run out.", "withdraw")
		TD._adv(s, s.tick + 1)
		t.check(TD._st(s, id) == "lapsed", "and it ends (%s)" % TD._st(s, id))

func test_a_civs_offer_in_its_last_tick(t) -> void:
	for what in ["before", "accept", "decline", "counter"]:
		var s = TDip._world()
		var cid: int = s.civs.civ_ids()[0]
		TDip._at(s, cid, 40)
		var d: Dictionary = s.diplo._write(cid, 0, 1, "offered", s.tick, s.tick + 3 * DAY, [TDip.Diplo._read_term({"k": "peace"})], 20, 0, "", {})
		s.tick = int(d.at) - (1 if what == "before" else 0)
		var c := Commands.diplo_accept(s.tick, int(d.id))
		if what == "decline":
			c = Commands.diplo_decline(s.tick, int(d.id))
		elif what == "counter":
			c = Commands.diplo_counter(s.tick, int(d.id), [{"k": "peace"}], 10, 0)
		var why: String = s.diplo.offer_refusal(s, 0, c) if what == "counter" else s.diplo.answer_refusal(s, 0, c)
		TDip._do(s, 0, c)
		if what == "before":
			t.check(why == "" and String(d.state) == "signed", "a tick before the end it counts (%s, %s)" % [why, d.state])
			continue
		t.check(why == "That offer is no longer open." and String(d.state) == "offered", "%s: too late (%s, %s)" % [what, why, d.state])
		s.diplo.step(s)
		t.check(String(d.state) == "lapsed", "%s: it ends in that tick (%s)" % [what, d.state])

# --- 8. Who guards a house: the army's index says the same as a walk over everybody ---------------------

static func _guarded_slow(army, f: int, c: Array, reach: int) -> bool:
	for u in army.n:
		if army.is_live(u) and int(army.faction[u]) == f and army.state[u] != AD.St.DOWNED and army.state[u] != AD.St.ROUT and not army._wavers(u) \
				and TownFight._dist(army.x[u] / AD.SUB, army.y[u] / AD.SUB, c[0], c[1]) <= reach:
			return true
	return false

func test_guards_from_the_index(t) -> void:
	var w := TF._siege(t)
	var s = w[0]
	if s == null:
		return
	var a = s.army
	var rng := RandomNumberGenerator.new()
	rng.seed = 5
	var yes := 0
	var bad := 0
	for n in 200:
		var f: int = AD.Faction.CIV_FIRST + n % 3
		var at := Vector2i(rng.randi_range(-12, 12) if n % 4 == 0 else rng.randi_range(0, Defs.WORLD_W - 1), rng.randi_range(40, Defs.WORLD_H - 40))
		var reach: int = [Raids.LOOT_REACH_TILES, 1, 13, 20][n % 4 if n < 100 else rng.randi_range(0, 3)]
		var us: Array = []
		for i in rng.randi_range(1, 5):
			var g := f if rng.randi_range(0, 2) > 0 else (f + 1 if rng.randi_range(0, 1) == 0 else AD.player_faction(0))
			var x := posmod(at.x + rng.randi_range(-reach - 4, reach + 4), Defs.WORLD_W)
			var u: int = a.spawn("guard", g, x * AD.SUB + rng.randi_range(0, AD.SUB - 1), (at.y + rng.randi_range(-reach - 4, reach + 4)) * AD.SUB + rng.randi_range(0, AD.SUB - 1), a.squads.create(g))
			if u < 0:
				continue
			us.append(u)
			match rng.randi_range(0, 7):
				0: a.state[u] = AD.St.ROUT
				1: a.morale[u] = 0
				2: a.state[u] = AD.St.DOWNED
				3:                       # aboard a craft: off the map's index
					a._occ_dec(a.tk[u], a.faction[u])
					a.spatial.remove(u)
					a.ships.riding[u] = 0
		var c := [posmod(at.x, Defs.WORLD_W) if n % 8 != 0 else at.x, at.y]
		var old := _guarded_slow(a, f, c, reach)
		yes += int(old)
		bad += int(TownFight._guarded(a, f, c, reach) != old)
		for u in us:
			a.ships.riding.erase(u)
	t.check(bad == 0 and yes > 40 and yes < 160, "200 places, the same answer (%d differ, %d guarded)" % [bad, yes])

## The cost of a big siege, printed (not judged: clouds differ).
func test_say_what_a_big_siege_costs(t) -> void:
	var w := TF._siege(t)
	var s = w[0]
	if s == null:
		return
	var sid: int = w[2]
	TF._troops(s, 240, w[3], w[4])
	TF._steps(s, 30 - s.tick % 30 + 1)
	t.check(s.town_fight.fighting(sid), "a big fight")
	var lay: Dictionary = s.civs.layout(sid)
	var f: int = AD.Faction.CIV_FIRST + w[1]
	var c := [lay.plaza[0], lay.plaza[1]]
	var q0 := Time.get_ticks_usec()
	for i in 200:
		_guarded_slow(s.army, f, [c[0] + 40 + i % 5, c[1]], Raids.LOOT_REACH_TILES)
	var q1 := Time.get_ticks_usec()
	for i in 200:
		TownFight._guarded(s.army, f, [c[0] + 40 + i % 5, c[1]], Raids.LOOT_REACH_TILES)
	var q2 := Time.get_ticks_usec()
	var sum := 0
	var top := 0
	for i in 40:
		TF._steps(s, 30 - s.tick % 30)
		var a := Time.get_ticks_usec()
		s.town_fight.step(s)
		var d := Time.get_ticks_usec() - a
		sum += d
		top = maxi(top, d)
		s.step()
	print("SAY SIEGE army rows %d live %d: one look by walking %d us, by the index %d us (x200); a pass of the town fight mean %d us, worst %d us" % [
		s.army.n, s.army.live, q1 - q0, q2 - q1, sum / 40, top])
