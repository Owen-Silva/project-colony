extends RefCounted
## Raids core tests (stage 5 army, wave 0 lane A5a): the exact scaling table, the co-op curve for 1-6 players,
## the same schedule from the same seed (and per-tick == event stepping), Peaceful = no raids, target selection
## (most undefended wealth, round robin, cooldown), the offline / new-colony reduced-strength rules, camp
## defeat + loot + regrow, and a save round trip through JSON. Pure sim objects, no World: each test is fast.

const Defs = preload("res://sim/defs.gd")
const Raids = preload("res://sim/army/raids.gd")
const Families = preload("res://sim/families.gd")

const DAY := Defs.DAY_TICKS
const CHILL := Defs.Difficulty.CHILL
const HARD := Defs.Difficulty.HARD
const PEACEFUL := Defs.Difficulty.PEACEFUL

# --- Helpers --------------------------------------------------------------------------------------------

## n colonies 600 tiles apart on one row, all founded at tick 0, a little defence on the higher pids.
static func _world(seed_: int, diff: int, n: int):
	var r = Raids.new()
	r.setup(seed_, diff)
	for p in n:
		r.set_colony(p, 1000 + p * 600, 2000, 20000 + p * 5000, 2 * p, 0, p % 2 == 1)
	return r

## A stand-in for the sim: steps in chunks of a tenth of a day; every raid that arrives is resolved with half
## its men back home and 5 loot.
static func _drive(r, from_t: int, to_t: int) -> void:
	var t := from_t
	while t < to_t:
		t = mini(t + DAY / 10, to_t)
		r.run_until(t)
		if r.arrived_count() > 0:
			for rid in r.take_arrived():
				var info: Dictionary = r.raid_info(rid)
				r.resolve_raid(rid, int(info.units) / 2, 5, t)

static func _has_float(v) -> bool:
	if typeof(v) == TYPE_FLOAT:
		return true
	if v is Dictionary:
		for k in v.keys():
			if _has_float(v[k]):
				return true
	elif v is Array:
		for x in v:
			if _has_float(x):
				return true
	return false

# --- Scaling ------------------------------------------------------------------------------------------------

func test_army_raids_coop_curve_1_to_6(t) -> void:
	var want := [10000, 11500, 13000, 14500, 16000, 17500]
	for n in range(1, 7):
		t.check(Raids.coop_bp(n) == want[n - 1], "coop_bp(%d) = %d, want %d" % [n, Raids.coop_bp(n), want[n - 1]])
	t.check(Raids.coop_bp(0) == 10000 and Raids.coop_bp(9) == 17500, "coop_bp clamps to 1..6 players")
	# More present players never means weaker raids, for every day and difficulty.
	for diff in [CHILL, HARD]:
		for day in [0, 5, 10, 30, 90]:
			var prev := 0
			for n in range(1, 7):
				var u: int = Raids.raid_units(day, diff, 0, n, 10000)
				t.check(u >= prev, "raid_units non-decreasing in players (diff %d day %d n %d)" % [diff, day, n])
				prev = u
	t.check(Raids.raid_units(30, CHILL, 0, 6, 10000) > Raids.raid_units(30, CHILL, 0, 1, 10000),
		"a 6-player server faces stronger raids per colony")

func test_army_raids_scaling_table_exact(t) -> void:
	# raid units = base(day) x (1 + lure) x coop(n) x mod, rounded half up; undefended 0, no reduction.
	var days := [0, 10, 30, 90]
	var want := {
		CHILL: [[3, 3, 4, 4, 5, 5], [6, 7, 8, 9, 10, 11], [13, 15, 17, 19, 21, 23], [30, 35, 39, 44, 48, 53]],
		HARD: [[4, 5, 5, 6, 6, 7], [9, 10, 12, 13, 14, 16], [19, 22, 25, 28, 30, 33], [49, 56, 64, 71, 78, 86]],
	}
	for diff in [CHILL, HARD]:
		for i in days.size():
			var row := []
			for n in range(1, 7):
				row.append(Raids.raid_units(days[i], diff, 0, n, 10000))
			t.check(row == want[diff][i], "scaling diff %d day %d: %s, want %s" % [diff, days[i], str(row), str(want[diff][i])])
			print("  raids scaling %s day %d (1..6 players): %s" % ["chill" if diff == CHILL else "hard", days[i], str(row)])
	# Wealth lure (capped at +40 %), the offline/protection half, Peaceful and a full shield.
	t.check(Raids.raid_units(30, CHILL, 100000, 6, 10000) == 32, "lure cap: 13 x 1.4 x 1.75 = 31.85 -> 32")
	t.check(Raids.raid_units(30, CHILL, 0, 1, 5000) == 7, "offline half: 6.5 -> 7")
	t.check(Raids.raid_units(0, CHILL, 0, 1, 5000) == 2, "offline half at day 0: 1.5 -> 2")
	t.check(Raids.raid_units(30, CHILL, 0, 1, 0) == 0, "mod 0 = a full shield")
	for n in range(1, 7):
		t.check(Raids.raid_units(30, PEACEFUL, 1000000, n, 10000) == 0, "Peaceful scales to 0 (n %d)" % n)
	# Colony strength: defence covers wealth, which lowers the lure.
	t.check(Raids.undefended(20000, 50) == 15000 and Raids.lure_bp(15000) == 600, "defence covers DEF_COVER wealth each")
	t.check(Raids.undefended(1000, 50) == 0, "fully defended wealth lures nothing")
	# Deterministic: same inputs, same answer, ints only.
	t.check(typeof(Raids.raid_units(30, HARD, 5000, 4, 7500)) == TYPE_INT, "raid_units is an int")
	t.check(Raids.raid_units(30, HARD, 5000, 4, 7500) == Raids.raid_units(30, HARD, 5000, 4, 7500), "pure function")

# --- Schedule ------------------------------------------------------------------------------------------------

func test_army_raids_same_seed_same_schedule(t) -> void:
	var a = _world(4242, CHILL, 3)
	var b = _world(4242, CHILL, 3)
	var c = _world(9191, CHILL, 3)
	_drive(a, 0, 40 * DAY)
	_drive(b, 0, 40 * DAY)
	_drive(c, 0, 40 * DAY)
	t.check(a.launched > 0, "raids launched in 40 days (got %d)" % a.launched)
	t.check(a.camp_count() >= 3, "camps spawned per colony (got %d)" % a.camp_count())
	t.check(a.sched_hash == b.sched_hash and a.launched == b.launched, "same seed, same raid schedule")
	t.check(a.canonical() == b.canonical(), "same seed, same canonical state")
	t.check(a.canonical() != c.canonical(), "another seed gives another world (camp sites, phases)")
	print("  raids 40 days chill 3 colonies: camps %d launched %d hash %d" % [a.camp_count(), a.launched, a.sched_hash])

func test_army_raids_tick_equals_run_until(t) -> void:
	var a = _world(777, HARD, 2)
	var b = _world(777, HARD, 2)
	for tk in 6 * DAY + 1:
		a.tick(tk)
	b.run_until(6 * DAY)
	t.check(a.launched > 0, "hard raids launched in 6 days (got %d)" % a.launched)
	t.check(a.canonical() == b.canonical(), "tick() every tick == run_until() over events")
	t.check(a.take_arrived() == b.take_arrived(), "same arrivals in the same order")

func test_army_raids_peaceful_no_raids(t) -> void:
	var r = _world(4242, PEACEFUL, 3)
	_drive(r, 0, 40 * DAY)
	t.check(r.camp_count() == 0 and r.raid_count() == 0 and r.launched == 0, "Peaceful: no camps, no raids")
	t.check(r.canonical().is_empty(), "Peaceful leaves the hash untouched")
	# The host switching to Chill (a WORLD command on a tick) starts camps from the next day.
	r.set_difficulty(CHILL, 40 * DAY)
	_drive(r, 40 * DAY, 50 * DAY)
	t.check(r.camp_count() > 0, "Chill after Peaceful: camps appear")
	# An empty Raids (no colonies) costs nothing and saves nothing.
	var e = Raids.new()
	e.setup(1, CHILL)
	_drive(e, 0, 5 * DAY)
	t.check(e.is_empty() and e.to_dict().is_empty() and e.canonical().is_empty(), "no colonies: empty")

func test_army_raids_six_players_all_raided(t) -> void:
	var r = Raids.new()
	r.setup(60606, CHILL)
	for p in 6:
		r.set_colony(p, 1000 + p * 700, 2000, 30000, 0, 0, false)
	_drive(r, 0, 30 * DAY)
	for p in 6:
		t.check(r.colony_field(p, Raids.K_RAIDS) >= 1, "colony %d raided at least once in 30 days" % p)
	t.check(r.present_players() == 6, "six present players")
	print("  raids 6 players 30 days: camps %d launched %d" % [r.camp_count(), r.launched])

func test_army_raids_party_composition(t) -> void:
	var r = _world(31337, HARD, 2)
	r.run_until(70 * DAY)
	var seen := 0
	for rid in r.take_arrived():
		var info: Dictionary = r.raid_info(rid)
		var k: Dictionary = info.kinds
		var sum := int(k.bandit_thug) + int(k.bandit_archer) + int(k.bandit_sapper) + int(k.bandit_boss)
		t.check(sum == int(info.units), "party kinds add up (%d vs %d)" % [sum, int(info.units)])
		t.check(int(k.bandit_thug) >= 0, "melee never negative")
		t.check(bool(info.killers), "Hard parties are killers")
		seen += 1
	t.check(seen > 0, "parties arrived to inspect")

# --- Targeting -------------------------------------------------------------------------------------------------

func test_army_raids_target_weakest_round_robin(t) -> void:
	var r = Raids.new()
	r.setup(5, CHILL)
	r.set_colony(0, 1000, 2000, 10000, 0, 0, false)
	r.set_colony(1, 1200, 2000, 30000, 0, 0, false)
	var c: int = r.add_camp(1100, 2000, 0, 0)
	var tk := 10 * DAY
	t.check(r.pick_target(c, tk) == 1, "most undefended wealth is the target")
	r.set_colony(1, 1200, 2000, 30000, 250, 0, false)   # 25000 covered: 5000 left
	t.check(r.pick_target(c, tk) == 0, "a well-defended colony stops being the target")
	r.set_colony(1, 1200, 2000, 10000, 0, 0, false)     # tie
	t.check(r.pick_target(c, tk) == 0, "tie, no history: lower pid")
	r.last_target = 0
	t.check(r.pick_target(c, tk) == 1, "tie: round robin after the last target")
	r.last_target = 1
	t.check(r.pick_target(c, tk) == 0, "never the same colony twice in a row")
	r.set_colony(0, 1000, 2000, 50000, 0, 0, false)
	r.last_target = 0
	t.check(r.pick_target(c, tk) == 1, "not twice in a row even when richest")
	r.cols[1 * Raids.K_N + Raids.K_LAST_RAID] = tk - 10
	t.check(r.pick_target(c, tk) == 0, "per-colony cooldown: the other one when the other is cooling down")
	r.cols[0 * Raids.K_N + Raids.K_LAST_RAID] = tk - 10
	t.check(r.pick_target(c, tk) == -1, "both cooling down: no target")
	t.check(r.pick_target(c, tk + Raids.TARGET_COOLDOWN_TICKS) >= 0, "cooldown ends")
	# Out of reach.
	var far: int = r.add_camp(4000, 2000, 0, 0)
	t.check(r.pick_target(far, tk + 2 * DAY) == -1, "colonies beyond the camp's reach are never targeted")

# --- Offline / protection --------------------------------------------------------------------------------------

func test_army_raids_offline_and_protection(t) -> void:
	var r = Raids.new()
	r.setup(9, CHILL)
	r.set_colony(0, 1000, 2000, 10000, 0, 0, false)
	r.set_colony(1, 2000, 2000, 10000, 0, DAY, false)
	t.check(Raids.OFFLINE_RAID_BP == 0 and Raids.PROTECTED_RAID_BP == 0, "Owen's table: both are full shields")
	t.check(Raids.OFFLINE_GRACE_TICKS == 5 * 60 * 30 and Raids.RETURN_WINDOW_TICKS == 2 * 60 * 30 \
		and Defs.DAY_TICKS == 30 * 600, "5 min grace / 2 min return at 30 tps")
	t.check(Raids.PROTECTION_TICKS == 2 * DAY, "protection = 2 in-game days")
	t.check(r.colony_protected(0, DAY - 1) and not r.colony_protected(0, 2 * DAY), "2-day protection from founding")
	t.check(r.colony_mod_bp(0, DAY) == 0 and r.colony_shielded(0, DAY), "protected: full shield")
	t.check(r.colony_mod_bp(0, 2 * DAY - 1) == 0 and r.colony_mod_bp(0, 2 * DAY) == 10000, "shield ends at 2 days")
	t.check(r.colony_mod_bp(1, DAY / 2) == 10000, "protection starts at the founding tick")
	t.check(r.colony_mod_bp(0, 3 * DAY) == 10000, "full strength after protection")
	t.check(r.colony_mod_bp(5, 0) == 10000 and r.colony_mod_bp(-1, 0) == 10000, "unknown colony: no shield")
	t.check(r.present_players() == 2, "both online")
	var off := 3 * DAY
	r.set_presence(0, false, off)
	t.check(r.present_players() == 1, "offline players do not count as present")
	t.check(r.colony_mod_bp(0, off + Raids.OFFLINE_GRACE_TICKS - 1) == 10000, "grace: no shield right after a disconnect")
	t.check(r.colony_mod_bp(0, off + Raids.OFFLINE_GRACE_TICKS) == 0, "offline after the grace: full shield")
	var back := off + Raids.OFFLINE_GRACE_TICKS + 5000
	r.set_presence(0, true, back)
	t.check(r.colony_mod_bp(0, back + 1) == 0, "return window after reconnecting: still shielded")
	t.check(r.colony_mod_bp(0, back + Raids.RETURN_WINDOW_TICKS - 1) == 0 \
		and r.colony_mod_bp(0, back + Raids.RETURN_WINDOW_TICKS) == 10000, "shield drops 2 minutes after reconnect")
	# A short drop (under the grace) gives no return window.
	r.set_presence(0, false, back + 100000)
	r.set_presence(0, true, back + 100100)
	t.check(r.colony_mod_bp(0, back + 100101) == 10000, "a short drop is not an exploit")
	# Chill re-protection after a defeat.
	r.reprotect(0, 20 * DAY)
	t.check(r.colony_mod_bp(0, 21 * DAY) == 0, "reprotect gives the same full 2-day shield")
	t.check(r.colony_mod_bp(0, 22 * DAY) == 10000, "reprotect ends after 2 days")
	t.check(Raids.strength_mod_bp(true, true) == 0 and Raids.strength_mod_bp(true, false) == 0 \
		and Raids.strength_mod_bp(false, true) == 0 and Raids.strength_mod_bp(false, false) == 10000, "mod table")
	t.check(Raids.raid_units(30, HARD, 99999, 6, r.colony_mod_bp(0, 21 * DAY)) == 0, "mod 0: an empty party is never sized")

## A shielded colony is never a target; when every colony is shielded no raid launches.
func test_army_raids_shielded_never_targeted(t) -> void:
	var r = Raids.new()
	r.setup(5, CHILL)
	r.set_colony(0, 1000, 2000, 10000, 0, -10 * DAY, false)
	r.set_colony(1, 1200, 2000, 30000, 0, -10 * DAY, false)
	var c: int = r.add_camp(1100, 2000, 0, 0)
	var tk := 10 * DAY
	t.check(r.pick_target(c, tk) == 1, "richest unshielded colony first")
	r.reprotect(1, tk - 10)
	t.check(r.pick_target(c, tk) == 0, "the shielded richest colony is skipped")
	r.set_presence(0, false, tk - Raids.OFFLINE_GRACE_TICKS)
	t.check(r.pick_target(c, tk) == -1, "every colony shielded: no target")
	t.check(r.pick_target(c, tk) == r.pick_target(c, tk), "deterministic")
	# Whole world shielded for 20 days (everyone offline): nothing launches; online again: raids come.
	var w = _world(24680, HARD, 2)
	for p in 2:
		w.set_presence(p, false, 0)
	_drive(w, 0, 20 * DAY)
	t.check(w.launched == 0 and w.raid_count() == 0, "all shielded -> no raid launched (%d)" % w.launched)
	var w2 = _world(24680, HARD, 2)
	_drive(w2, 0, 20 * DAY)
	t.check(w2.launched > 0, "same world unshielded is raided (%d)" % w2.launched)

## A raid marching at a colony that is shielded by the time it arrives is called off: no party, men go home.
func test_army_raids_called_off_on_arrival(t) -> void:
	var m = _world(24680, HARD, 2)
	var tk := 0
	while m.raid_count() == 0 and tk < 20 * DAY:
		tk += 30
		m.run_until(tk)
	t.check(m.raid_count() >= 1, "a raid on the march")
	if m.raid_count() == 0:
		return
	var rid: int = m.raids[Raids.R_ID]
	var pid: int = m.raids[Raids.R_PID]
	var cid: int = m.raids[Raids.R_CAMP]
	var sent: int = m.raids[Raids.R_UNITS]
	var away_before: int = m.camp_field(cid, Raids.C_AWAY)
	var arrive: int = m.raids[Raids.R_ARRIVE]
	m.reprotect(pid, tk)
	m.run_until(arrive)
	var arrived: PackedInt32Array = m.take_arrived()
	t.check(not arrived.has(rid), "no party for a shielded target")
	t.check(m.raid_info(rid).is_empty() and m.called_off == 1, "the raid is gone (called off %d)" % m.called_off)
	t.check(m.camp_field(cid, Raids.C_AWAY) == away_before - sent, "the men walked home (away %d -> %d, sent %d)" % [away_before, m.camp_field(cid, Raids.C_AWAY), sent])
	var d: Dictionary = JSON.parse_string(JSON.stringify(m.to_dict()))
	var m2 = Raids.new()
	m2.from_dict(d)
	t.check(m2.called_off == 1 and m2.canonical() == m.canonical(), "called-off count saved and hashed")

## Creature packs: the shared rule (H12).
func test_army_raids_creature_pack(t) -> void:
	t.check(Raids.creature_pack(4, 10000) == 4 and Raids.creature_pack(2, 10000) == 2, "full strength: unchanged")
	t.check(Raids.creature_pack(4, 0) == 0 and Raids.creature_pack(2, 0) == 0, "full shield: no pack")
	t.check(Raids.creature_pack(4, 5000) == 2 and Raids.creature_pack(1, 1) == 1, "scaled half up, at least 1")
	t.check(Raids.creature_pack(0, 10000) == 0, "no creatures on Peaceful")
	var r = Raids.new()
	r.setup(1, HARD)
	r.set_colony(0, 1000, 2000, 0, 0, 0, false)
	t.check(Raids.creature_pack(4, r.colony_mod_bp(0, DAY)) == 0, "a protected colony gets no pack")
	t.check(Raids.creature_pack(4, r.colony_mod_bp(0, 3 * DAY)) == 4, "after protection: the full pack")

## Families: note_raid is integer, ascending, saved, and leaves raid-free families unchanged.
func test_army_raids_families_note_raid(t) -> void:
	var f = Families.new()
	t.check(not f.has_state(), "fresh families: no state (hash and save unchanged)")
	f.note_raid(1200)
	f.note_raid(900)
	t.check(f.has_state(), "a noted raid is state")
	var d: Dictionary = JSON.parse_string(JSON.stringify(f.to_save()))
	var g = Families.new()
	g._from_save(d)
	t.check(g._raids.size() == 2 and typeof(g._raids[0]) == TYPE_INT and int(g._raids[1]) == 1200,
		"round trip, ints, ascending (%s)" % [g._raids])
	t.check(g.canonical() == f.canonical(), "canonical equal after load")
	d.erase("raids")
	var old = Families.new()
	old._from_save(d)
	t.check(old._raids.is_empty(), "an old save without the key loads with no raids")

# --- Camps ------------------------------------------------------------------------------------------------------

func test_army_raids_camp_defeat_loot_regrow(t) -> void:
	var r = Raids.new()
	r.setup(11, CHILL)
	r.set_colony(0, 1000, 2000, 10000, 0, 0, false)
	var c: int = r.add_camp(1100, 2000, 0, 0)
	var g: int = r.camp_garrison(c)
	t.check(g == Raids.CAMP_START_STRENGTH, "a new camp holds its start strength")
	t.check(r.damage_camp(c, 1, 0, 100) == 0, "a standing camp gives no loot")
	t.check(r.camp_field(c, Raids.C_GRUDGE_PID) == 0, "attacking a camp leaves a grudge")
	var stock: int = r.camp_field(c, Raids.C_STOCK)
	var loot: int = r.damage_camp(c, 99, 0, 200)
	t.check(loot == Raids.LOOT_BASE + stock + r.camp_field(c, Raids.C_TIER) * Raids.LOOT_PER_TIER, "fallen camp: loot to the last hit (%d)" % loot)
	t.check(not r.camp_alive(c) and r.camp_garrison(c) == 0, "the camp has fallen")
	t.check(r.damage_camp(c, 1, 0, 300) == 0, "a fallen camp gives nothing more")
	r.run_until(200 + Raids.REGROW_DAYS * DAY - 1)
	t.check(not r.camp_alive(c), "no regrowth before REGROW_DAYS")
	r.run_until(200 + Raids.REGROW_DAYS * DAY)
	t.check(r.camp_alive(c) and r.camp_strength(c) == Raids.CAMP_START_STRENGTH, "the camp regrows in place")
	# Land taken (site_ok false) keeps it down.
	var r2 = Raids.new()
	r2.setup(11, CHILL)
	r2.set_colony(0, 1000, 2000, 10000, 0, 0, false)
	var c2: int = r2.add_camp(1100, 2000, 0, 0)
	r2.damage_camp(c2, 99, 0, 200)
	r2.site_ok = func(_x: int, _y: int) -> bool: return false
	r2.run_until(200 + (Raids.REGROW_DAYS + 3) * DAY)
	t.check(not r2.camp_alive(c2), "a building near the site keeps the camp from regrowing")

func test_army_raids_camps_grow_and_spawn(t) -> void:
	var r = _world(2024, CHILL, 1)
	r.site_ok = func(_x: int, _y: int) -> bool: return true
	r.run_until(1)
	t.check(r.camp_count() == Raids.CAMPS_PER_COLONY_START, "one camp per colony at the start")
	var cxy: Vector2i = r.camp_xy(0)
	var d: int = Raids._cheb(cxy.x, cxy.y, 1000, 2000)
	t.check(d >= Raids.CAMP_DIST_MIN and d <= Raids.CAMP_DIST_MAX, "camp ring distance %d" % d)
	r.run_until(10 * DAY)
	t.check(r.camp_count() == 2, "a second camp on day 10 (got %d)" % r.camp_count())
	r.run_until(61 * DAY)
	t.check(r.camp_count() == Raids.CAMPS_PER_COLONY_MAX, "camp count capped per colony (got %d)" % r.camp_count())
	t.check(r.camp_field(0, Raids.C_TIER) >= 2, "tier rises with the world clock")

# --- Save -----------------------------------------------------------------------------------------------------

func test_army_raids_save_roundtrip(t) -> void:
	var a = _world(13579, CHILL, 3)
	_drive(a, 0, 12 * DAY)
	t.check(a.camp_count() > 0, "state to save")
	var d: Dictionary = a.to_dict()
	t.check(not _has_float(d), "save holds no floats")
	for v in a.canonical():
		t.check(typeof(v) == TYPE_INT, "hash words are ints")
		break
	var parsed = JSON.parse_string(JSON.stringify(d))
	t.check(parsed is Dictionary, "save survives JSON")
	var b = Raids.new()
	b.setup(0, PEACEFUL)
	b.from_dict(parsed)
	t.check(b.canonical() == a.canonical(), "canonical equal after load")
	t.check(b.seed == a.seed and b.difficulty == a.difficulty, "seed and difficulty restored")
	_drive(a, 12 * DAY, 30 * DAY)
	_drive(b, 12 * DAY, 30 * DAY)
	t.check(a.launched > 0 and a.canonical() == b.canonical(), "same future after load (launched %d)" % a.launched)
	# Mid-march save (a raid on its way).
	var m = _world(24680, HARD, 2)
	var tk := 0
	while m.raid_count() == 0 and tk < 20 * DAY:
		tk += 30
		m.run_until(tk)
	t.check(m.raid_count() > 0, "a raid on the march to save")
	var m2 = Raids.new()
	m2.from_dict(JSON.parse_string(JSON.stringify(m.to_dict())))
	t.check(m2.canonical() == m.canonical(), "mid-march round trip")
	m.run_until(tk + DAY)
	m2.run_until(tk + DAY)
	t.check(m.canonical() == m2.canonical() and m.take_arrived() == m2.take_arrived(), "same arrivals after load")
	# Empty in, empty out.
	var e = Raids.new()
	e.from_dict({})
	t.check(e.is_empty() and e.to_dict().is_empty(), "absent key = fresh")
