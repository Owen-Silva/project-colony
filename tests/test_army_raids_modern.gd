extends RefCounted
## v0.2.1 lane L9 (army-modern 6.3): raids by era. Raid era = min(colony era, world tier) fixed at launch; the
## per-era party kinds (musket / bomber at era 1, gunner / technical at era 2) always add up to the v0.2.0 slots;
## era-0 worlds (no hook, or a hook returning 0) hash exactly as before; era rows save, load and drop on resolve;
## arms loot from the armoury and private shops under the loot caps. Pure sim objects, no World.

const Defs = preload("res://sim/defs.gd")
const Raids = preload("res://sim/army/raids.gd")
const ArmsScr = preload("res://sim/army/arms.gd")

const DAY := Defs.DAY_TICKS
const CHILL := Defs.Difficulty.CHILL
const HARD := Defs.Difficulty.HARD

## The ArmsMarket surface loot_arms reads: makers_n(), mk rows (MC ints, bid in column M_BID = 0), loot(bid).
class FakeMarket:
	var mk := PackedInt32Array()
	var held := {}
	var calls: Array = []
	func add(bid: int, n: int) -> void:
		var row := PackedInt32Array()
		row.resize(11)
		row[0] = bid
		mk.append_array(row)
		held[bid] = n
	func makers_n() -> int:
		return mk.size() / 11
	func loot(bid: int) -> Array:
		calls.append(bid)
		var n: int = held.get(bid, 0)
		held[bid] = 0
		return [[6, 0, n]] if n > 0 else []

static func _world(seed_: int, diff: int, n: int, era: int):
	var r = Raids.new()
	r.setup(seed_, diff)
	if era >= 0:
		r.colony_era = func(_pid: int) -> int: return era
	for p in n:
		r.set_colony(p, 1000 + p * 600, 2000, 20000 + p * 5000, 2 * p, 0, p % 2 == 1)
	return r

static func _drive(r, from_t: int, to_t: int, seen: Array) -> void:
	var t := from_t
	while t < to_t:
		t = mini(t + DAY / 10, to_t)
		r.run_until(t)
		if r.arrived_count() > 0:
			for rid in r.take_arrived():
				var info: Dictionary = r.raid_info(rid)
				seen.append(info)
				r.resolve_raid(rid, int(info.units) / 2, 5, t)

static func _kinds_sum(k: Dictionary) -> int:
	var s := 0
	for kind in Raids.KINDS_ALL:
		s += int(k[kind])
	return s

func test_army_raids_modern_era_kinds_table(t) -> void:
	var k0: Dictionary = Raids.era_kinds(5, 2, 1, 1, 0, 0)
	t.check(int(k0.bandit_thug) == 5 and int(k0.bandit_archer) == 2 and int(k0.bandit_sapper) == 1
		and int(k0.bandit_boss) == 1, "era 0 = the v0.2.0 kinds")
	t.check(int(k0.bandit_musket) + int(k0.bandit_gunner) + int(k0.bandit_bomber) + int(k0.bandit_technical) == 0,
		"era 0 fields no modern bandit")
	var k1: Dictionary = Raids.era_kinds(5, 2, 1, 1, 1, 1)
	t.check(int(k1.bandit_thug) == 3 and int(k1.bandit_musket) == 2, "era 1: half the thugs (rounded down) carry muskets")
	t.check(int(k1.bandit_bomber) == 1 and int(k1.bandit_sapper) == 0, "era 1: the bomber replaces the sapper")
	t.check(int(k1.bandit_archer) == 2 and int(k1.bandit_boss) == 1 and int(k1.bandit_technical) == 0,
		"era 1 keeps archers and the boss (tech flag ignored below era 2)")
	var k2: Dictionary = Raids.era_kinds(4, 2, 0, 1, 2, 1)
	t.check(int(k2.bandit_gunner) == 2 and int(k2.bandit_archer) == 0, "era 2: gunners replace archers")
	t.check(int(k2.bandit_technical) == 1 and int(k2.bandit_boss) == 0, "era 2 + tech: the boss slot is a technical")
	var k2b: Dictionary = Raids.era_kinds(4, 2, 0, 1, 2, 0)
	t.check(int(k2b.bandit_boss) == 1 and int(k2b.bandit_technical) == 0, "era 2 without tech keeps the boss")
	for k in [k0, k1, k2, k2b]:
		t.check(k.size() == Raids.KINDS_ALL.size(), "every kind key present")
	t.check(_kinds_sum(k1) == 9 and _kinds_sum(k2) == 7, "kinds add up to the slots")

func test_army_raids_modern_era_is_min_colony_and_tier(t) -> void:
	for ce in [1, 2]:
		var r = _world(31337, HARD, 2, ce)
		var seen: Array = []
		_drive(r, 0, 90 * DAY, seen)
		var by_era := [0, 0, 0]
		for info in seen:
			var want := mini(ce, Raids.tier_for_day(int(info.launch) / DAY))
			t.check(int(info.era) == want, "raid era = min(colony %d, tier) (%d vs %d)" % [ce, int(info.era), want])
			t.check(_kinds_sum(info.kinds) == int(info.units), "era %d kinds add up" % int(info.era))
			t.check(bool(info.unsupplied), "bandits are never supplied")
			by_era[int(info.era)] += 1
		t.check(seen.size() > 0, "raids arrived (colony era %d)" % ce)
		t.check(by_era[1] + by_era[2] > 0, "later raids carry an era (%s)" % str(by_era))
		if ce == 2:
			t.check(by_era[2] > 0, "tier 2 world + era 2 colony = era 2 raids (%s)" % str(by_era))
		else:
			t.check(by_era[2] == 0, "never ahead of the colony (%s)" % str(by_era))
		t.check(r.r_era.size() == 0 or r.raid_count() > 0, "era rows leave with their raids")
		for e in r.r_era.size() / 3:
			t.check(r._raid_row(int(r.r_era[e * 3])) >= 0, "every era row belongs to a live raid")

func test_army_raids_modern_era0_hash_unchanged(t) -> void:
	var a = _world(4242, HARD, 2, -1)   # no hook (v0.2.0)
	var b = _world(4242, HARD, 2, 0)    # hook says era 0
	var c = _world(4242, HARD, 2, 2)    # era 2 colony: same schedule, era rows on top
	var sa: Array = []
	var sb: Array = []
	var sc: Array = []
	_drive(a, 0, 70 * DAY, sa)
	_drive(b, 0, 70 * DAY, sb)
	_drive(c, 0, 70 * DAY, sc)
	t.check(a.launched > 0, "raids launched")
	t.check(a.canonical() == b.canonical(), "an era-0 hook hashes exactly like no hook")
	t.check(a.to_dict().has("r_era") == false and b.to_dict().has("r_era") == false, "era 0 saves no era rows")
	t.check(a.launched == c.launched and a.sched_hash == c.sched_hash, "the era never changes the schedule")
	t.check(sa.size() == sc.size(), "same arrivals at any era")
	for i in mini(sa.size(), sc.size()):
		t.check(int(sa[i].units) == int(sc[i].units), "same party size at any era")

func test_army_raids_modern_save_roundtrip(t) -> void:
	var m = _world(24680, HARD, 2, 2)
	var tk := 25 * DAY
	m.run_until(tk)
	m.take_arrived()
	while m.r_era.is_empty() and tk < 80 * DAY:
		tk += 30
		m.run_until(tk)
	t.check(not m.r_era.is_empty(), "an era raid on the march to save")
	var d: Dictionary = m.to_dict()
	t.check(d.has("r_era"), "era rows saved while they exist")
	var m2 = Raids.new()
	m2.colony_era = func(_pid: int) -> int: return 2
	m2.from_dict(JSON.parse_string(JSON.stringify(d)))
	t.check(m2.canonical() == m.canonical(), "era rows survive JSON (hash equal)")
	var rid := int(m.r_era[0])
	t.check(m2.raid_era(rid) == m.raid_era(rid) and str(m2.raid_info(rid).kinds) == str(m.raid_info(rid).kinds),
		"same era and party after load")
	m.run_until(tk + 3 * DAY)
	m2.run_until(tk + 3 * DAY)
	t.check(m.canonical() == m2.canonical(), "same future after load")
	m.resolve_raid(rid, 0, 0, tk + 3 * DAY)
	t.check(m.raid_era(rid) == 0 and m._era_row(rid) < 0, "resolve drops the era row")
	var old = Raids.new()
	old.from_dict({"v": 1, "diff": HARD, "seed": "1", "camps": [], "raids": [], "cols": []})
	t.check(old.r_era.is_empty(), "a v0.2.0 save (no r_era key) loads with no era rows")

func test_army_raids_modern_loot_armoury(t) -> void:
	var a = ArmsScr.new()
	a.add(ArmsScr.Arms.MUSKET, 0, 50)
	a.add(ArmsScr.Arms.ARROWS, 0, 200)
	t.check(Raids.loot_arms(a, null, 0, 1000) == 0 and a.total(ArmsScr.Arms.MUSKET) == 50, "Peaceful (0 %) takes nothing")
	t.check(Raids.loot_arms(a, null, 10, 0) == 0, "no carry, no loot")
	var got := Raids.loot_arms(a, null, 10, 1000)
	t.check(got == 25, "Chill takes 10 %% of the armoury (%d)" % got)
	t.check(a.total(ArmsScr.Arms.MUSKET) == 45 and a.total(ArmsScr.Arms.ARROWS) == 180, "in proportion per cell")
	var b = ArmsScr.new()
	b.add(ArmsScr.Arms.MUSKET, 0, 50)
	b.add(ArmsScr.Arms.MUSKET, 2, 3)
	b.add(ArmsScr.Arms.ARROWS, 0, 200)
	got = Raids.loot_arms(b, null, 100, 30)
	t.check(got == 30, "Hard is limited by carry (%d)" % got)
	t.check(b.total(ArmsScr.Arms.MUSKET) + b.total(ArmsScr.Arms.ARROWS) == 223, "exactly the carried units left")
	got = Raids.loot_arms(b, null, 100, 100000)
	t.check(got == 223 and b.is_empty(), "Hard with room takes it all")

func test_army_raids_modern_loot_shops(t) -> void:
	var fm := FakeMarket.new()
	fm.add(7, 4)
	fm.add(3, 4)
	fm.add(5, 4)
	t.check(Raids.loot_arms(null, fm, 10, 1000) == 0 and fm.calls.is_empty(), "Chill with 3 shops reaches none")
	var got := Raids.loot_arms(null, fm, 100, 6)
	t.check(got == 6, "carry caps the shop loot (%d)" % got)
	t.check(fm.calls == [3, 5], "shops in ascending building id, stop when full (%s)" % str(fm.calls))
	var fm2 := FakeMarket.new()
	for i in 10:
		fm2.add(100 - i, 2)
	got = Raids.loot_arms(null, fm2, 10, 1000)
	t.check(got == 2 and fm2.calls == [91], "Chill with 10 shops reaches one, the lowest id (%s)" % str(fm2.calls))
	var a = ArmsScr.new()
	a.add(ArmsScr.Arms.RIFLE, 1, 10)
	var fm3 := FakeMarket.new()
	fm3.add(1, 5)
	got = Raids.loot_arms(a, fm3, 100, 12)
	t.check(got == 12 and a.is_empty(), "armoury first, then shops with what carry is left (%d)" % got)
