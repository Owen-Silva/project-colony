extends RefCounted
## v0.2.1 lane L5 (army-modern 3.5, 6.1): the barracks side of arms. Kit taken at enlist (best grade first), the
## E_ARMS refusal, discharge returning the kit, retrain, loadout fill, depot crews, crew bail-out, the colony's
## armoury + arms market (slow tick from the Sim, save / load, old saves, hash). Fake colony + fake army for the
## barracks rules; a real Sim for the colony fields. Auto-discovered by run_tests.gd.

const B = preload("res://sim/army/barracks.gd")
const CA = preload("res://sim/colony_army.gd")
const AD = preload("res://sim/army/army_defs.gd")
const Arms = preload("res://sim/army/arms.gd")
const MarketScr = preload("res://sim/army/arms_market.gd")
const Sim = preload("res://sim/sim.gd")

const A = Arms.Arms
const SEED := 515151
const BID := 500
const DEPOT := 700
const NOW := 1000

class FakeSquads:
	var n := 0
	var members := {}
	func create(_fac: int) -> int:
		n += 1
		members[n - 1] = 0
		return n - 1
	func is_live(s: int) -> bool:
		return members.has(s)
	func size(s: int) -> int:
		return int(members.get(s, 0))

class FakeArmy:
	var squads := FakeSquads.new()
	var defences = null   # as army.gd: no towers in this test
	var live_ := {}
	var x := {}
	var y := {}
	var xp := {}
	var rank := {}
	var squad := {}
	var kind := {}
	var faction := {}
	var hp := {}
	var hpmax := {}
	var qual := PackedInt32Array()
	func _init() -> void:
		qual.resize(256)
	func spawn(k, fac: int, px: int, py: int, sq: int = -1) -> int:
		var u := 0
		while live_.has(u) or kind.has(u):
			u += 1                     # never reuse a row in these tests (old rows stay readable)
		live_[u] = true; x[u] = px; y[u] = py; xp[u] = 0; rank[u] = 0; squad[u] = sq; kind[u] = k
		faction[u] = fac; hpmax[u] = 100000; hp[u] = 100000; qual[u] = 0
		if sq >= 0:
			squads.members[sq] += 1
		return u
	func kill(u: int) -> void:
		if live_.erase(u) and squad[u] >= 0:
			squads.members[squad[u]] -= 1
	func is_live(u: int) -> bool:
		return live_.has(u)
	# Matches Army.discharge_block(u) -> String (navy-n6): "" = nothing blocks the discharge (no ships in this fake).
	func discharge_block(_u: int) -> String:
		return ""

class FakeTech:
	func unlocked(_n: String) -> bool:
		return true

class FakeColony:
	var agents: Array = []
	var mil = null
	var arms = null
	var tech = FakeTech.new()
	var by_id := {}
	func building(id: int):
		return by_id.get(id)

static func _colony(n_idle: int):
	var c := FakeColony.new()
	c.arms = Arms.new()
	c.by_id[BID] = {"id": BID, "kind": "barracks", "done": true, "workers": 0}
	c.by_id[DEPOT] = {"id": DEPOT, "kind": "vehicle_depot", "done": true, "workers": 0}
	var id := 1
	for i in n_idle:
		c.agents.append({"id": id, "x": 256 * id + 128, "y": 128, "px": 256 * id + 128, "py": 128, "b": 0,
			"carry": -1, "amt": 0, "path": [], "task": {}, "work": 0, "wait": 0, "hp": 100, "down": false})
		id += 2
	return c

static func _rec(c, u: int) -> Array:
	return c.mil.sol[u] if c.mil != null and c.mil.sol.has(u) else []

static func _new_units(army, before: Dictionary) -> Array:
	var out: Array = []
	for u in army.live_:
		if not before.has(u):
			out.append(u)
	out.sort()
	return out

func _sim():
	var s = Sim.new()
	s.new_game(SEED)
	s.step()
	return s

# --- Enlist: kit, best grade first, E_ARMS ------------------------------------------------------------------------

func test_barracks_arms_enlist_takes_best_grade_first(t) -> void:
	var c = _colony(12)
	var army := FakeArmy.new()
	c.arms.add(A.BOW, 0, 2)
	c.arms.add(A.BOW, 1, 1)
	c.arms.add(A.BOW, 2, 1)
	c.arms.add(A.ARROWS, 0, 5)
	var e: String = CA.recruit(c, army, 0, BID, "archer", 2, NOW)
	t.check(e == "", "two archers recruit with bows in the armoury (%s)" % e)
	var us: Array = _new_units(army, {})
	t.check(us.size() == 2, "two rows")
	if us.size() != 2:
		return
	t.check(_rec(c, us[0])[CA.R_KIT] == [A.BOW, 2, A.ARROWS, 0], "first recruit gets the superior bow (%s)" % str(_rec(c, us[0])[CA.R_KIT]))
	t.check(_rec(c, us[1])[CA.R_KIT] == [A.BOW, 1, A.ARROWS, 0], "second gets the fine bow (%s)" % str(_rec(c, us[1])[CA.R_KIT]))
	t.check(army.qual[us[0]] == 2 and army.qual[us[1]] == 1, "army.qual = the main weapon's grade")
	t.check(c.arms.count(A.BOW, 2) == 0 and c.arms.count(A.BOW, 1) == 0 and c.arms.count(A.BOW, 0) == 2,
		"standard bows are left")
	t.check(c.arms.total(A.ARROWS) == 3, "one arrows unit each taken (%d left)" % c.arms.total(A.ARROWS))
	# A class with no kit (militia) needs nothing from the armoury.
	var e2: String = CA.recruit(c, army, 0, BID, "militia", 1, NOW)
	t.check(e2 == "", "militia recruit with no kit (%s)" % e2)

func test_barracks_arms_no_kit_refuses_e_arms(t) -> void:
	var c = _colony(12)
	var army := FakeArmy.new()
	c.arms.add(A.BOW, 0, 1)
	c.arms.add(A.ARROWS, 0, 9)
	var n0: int = c.agents.size()
	var e: String = CA.recruit(c, army, 0, BID, "archer", 2, NOW)
	t.check(e == B.E_ARMS % [2, "bows", 1], "two archers with one bow: E_ARMS (%s)" % e)
	t.check(e == "needs 2 bows (1 in the armoury)", "refusal text spells the item")
	t.check(c.agents.size() == n0 and c.mil == null and army.live_.is_empty(), "nothing drafted, no rows")
	t.check(c.arms.total(A.BOW) == 1 and c.arms.total(A.ARROWS) == 9, "nothing taken on a refusal")
	var e2: String = CA.recruit(c, army, 0, BID, "rifleman", 1, NOW)
	t.check(e2 == B.E_ARMS % [1, "musket", 0], "no musket at all: E_ARMS (%s)" % e2)
	c.arms = null
	var e3: String = CA.recruit(c, army, 0, BID, "archer", 1, NOW)
	t.check(e3.begins_with("needs 1 bow"), "no armoury refuses kitted classes too (%s)" % e3)

# --- Discharge returns the kit -------------------------------------------------------------------------------------

func test_barracks_arms_discharge_returns_kit(t) -> void:
	var c = _colony(12)
	var army := FakeArmy.new()
	c.arms.add(A.BOW, 2, 1)
	c.arms.add(A.ARROWS, 0, 1)
	t.check(CA.recruit(c, army, 0, BID, "archer", 1, NOW) == "", "recruit")
	t.check(c.arms.is_empty(), "the armoury gave its only kit")
	var u: int = _new_units(army, {})[0]
	var n0: int = c.agents.size()
	t.check(CA.discharge(c, army, [u]) == "", "discharge")
	t.check(c.arms.count(A.BOW, 2) == 1 and c.arms.count(A.ARROWS, 0) == 1, "kit back at the grade it was taken")
	t.check(c.agents.size() == n0 + 1 and c.mil == null and not army.is_live(u), "colonist back, row gone")

# --- Retrain ---------------------------------------------------------------------------------------------------------

func test_barracks_arms_retrain_swaps_kit(t) -> void:
	var c = _colony(12)
	var army := FakeArmy.new()
	c.arms.add(A.BOW, 1, 1)
	c.arms.add(A.ARROWS, 0, 2)
	t.check(CA.recruit(c, army, 0, BID, "archer", 1, NOW) == "", "recruit an archer")
	var u: int = _new_units(army, {})[0]
	army.xp[u] = 250
	army.rank[u] = 2
	var sq0: int = army.squad[u]
	# Refusals first (nothing changes).
	t.check(CA.retrain(c, army, [u], "crossbowman", NOW + 5) == B.E_ARMS % [1, "crossbow", 0], "no crossbow: E_ARMS")
	t.check(CA.retrain(c, army, [u], "militia", NOW + 5) == B.E_RETRAIN, "ranged -> melee of the same era refused")
	t.check(CA.retrain(c, army, [u], "cannon", NOW + 5) == B.E_RETRAIN, "never into a gun crew")
	t.check(CA.retrain(c, army, [u], "archer", NOW + 5) == B.E_RETRAIN, "same class refused")
	t.check(CA.retrain(c, army, [77], "crossbowman", NOW + 5) == B.E_NOT_SOLDIER, "not a soldier")
	t.check(army.is_live(u) and c.arms.count(A.BOW, 1) == 0, "refusals change nothing")
	c.arms.add(A.CROSSBOW, 2, 1)
	var before: Dictionary = army.live_.duplicate()
	var e: String = CA.retrain(c, army, [u], "crossbowman", NOW + 5)
	t.check(e == "", "archer -> crossbowman (same arm) (%s)" % e)
	var nu: Array = _new_units(army, before)
	t.check(nu.size() == 1 and not army.is_live(u), "a new row replaces the old one")
	if nu.size() != 1:
		return
	var v: int = nu[0]
	var r: Array = _rec(c, v)
	t.check(not r.is_empty() and not c.mil.sol.has(u), "the record moved to the new row")
	t.check(int(r[CA.R_CLS]) == B.cls_index("crossbowman"), "class is crossbowman")
	t.check(int(r[CA.R_GRAD]) == NOW + 5 + B.RETRAIN_TICKS, "retraining takes a day")
	t.check(r[CA.R_KIT] == [A.CROSSBOW, 2, A.ARROWS, 0], "new kit taken best grade first (%s)" % str(r[CA.R_KIT]))
	t.check(c.arms.count(A.BOW, 1) == 1 and c.arms.total(A.CROSSBOW) == 0, "old bow returned, crossbow taken")
	t.check(c.arms.total(A.ARROWS) == 1, "arrows: one back, one out (%d)" % c.arms.total(A.ARROWS))
	t.check(army.xp[v] == 250 and army.rank[v] == 2 and army.squad[v] == sq0, "xp, rank and squad kept")
	t.check(army.kind[v] == "crossbowman" and army.qual[v] == 2, "new unit kind and grade")
	# A later era may cross arms (crossbowman -> trooper needs its own kit).
	c.arms.add(A.ASSAULT_RIFLE, 0, 1)
	c.arms.add(A.CARTRIDGES, 0, 1)
	t.check(CA.retrain(c, army, [v], "machine_gunner", NOW + 9).begins_with("needs 1 machine gun"), "later era still needs its kit")
	t.check(CA.retrain(c, army, [v], "trooper", NOW + 9) == "", "to a later era of the same arm")

# --- Loadouts --------------------------------------------------------------------------------------------------------

func test_barracks_arms_loadout_fill(t) -> void:
	var c = _colony(20)
	var army := FakeArmy.new()
	c.arms.add(A.BOW, 0, 5)
	c.arms.add(A.ARROWS, 0, 5)
	var s: int = army.squads.create(AD.player_faction(0))
	t.check(CA.set_loadout(c, s, ["archer", "archer", "rifleman"]) == "", "set a loadout")
	t.check(CA.set_loadout(c, s, ["cannon"]) == B.E_LOADOUT, "guns are not loadout slots")
	t.check(CA.set_loadout(c, s, ["nope"]) == B.E_LOADOUT, "unknown class refused")
	var big: Array = []
	for i in B.LOADOUT_MAX + 1:
		big.append("archer")
	t.check(CA.set_loadout(c, s, big) == B.E_LOADOUT, "at most LOADOUT_MAX slots")
	var g: PackedInt32Array = CA.kit_gaps(c, army)
	t.check(g[A.BOW] == 2 and g[A.ARROWS] == 2 and g[A.MUSKET] == 1 and g[A.SHOT] == 1, "kit gaps of the empty slots")
	t.check(CA.recruit(c, army, 0, BID, "archer", 3, NOW) == "", "recruit three archers")
	var us: Array = _new_units(army, {})
	t.check(us.size() == 3 and army.squad[us[0]] == s and army.squad[us[1]] == s, "the first two fill the loadout's slots")
	t.check(us.size() == 3 and army.squad[us[2]] != s, "the third goes to the auto squad (slots full)")
	var view: Array = CA.loadout_view(c, army, s)
	t.check(view.size() == 3 and view[0][1] == us[0] and view[1][1] == us[1], "slots show their soldiers")
	t.check(view.size() == 3 and view[2] == ["rifleman", -1, "needs musket"], "empty slot says what it needs (%s)" % str(view[2] if view.size() == 3 else []))
	g = CA.kit_gaps(c, army)
	t.check(g[A.BOW] == 0 and g[A.MUSKET] == 1, "gaps drop as slots fill")
	t.check(CA.set_loadout(c, s, []) == "" and not c.mil.lo.has(s), "[] clears")

# --- Depot crews and bail-out --------------------------------------------------------------------------------------

func test_barracks_arms_depot_crews(t) -> void:
	var c = _colony(12)
	var army := FakeArmy.new()
	c.arms.add(A.LIGHT_TANK, 1, 1)
	c.arms.add(A.SHELLS, 0, 4)
	c.arms.add(A.CANNON, 0, 1)
	var pop0: int = CA.population(c)
	var n0: int = c.agents.size()
	t.check(CA.recruit(c, army, 0, BID, "light_tank", 1, NOW) == B.E_DEPOT, "tanks are not trained at a barracks")
	t.check(CA.recruit(c, army, 0, DEPOT, "archer", 1, NOW) == B.E_BARRACKS, "foot is not trained at a depot")
	var e: String = CA.recruit(c, army, 0, DEPOT, "light_tank", 1, NOW)
	t.check(e == "", "a light tank at the depot (%s)" % e)
	var u: int = _new_units(army, {})[0]
	var r: Array = _rec(c, u)
	t.check(c.agents.size() == n0 - 3, "three colonists crew it")
	t.check((r[CA.R_CREW] as Array).size() == 2, "two extra crew on the record")
	t.check(CA.population(c) == pop0, "crews still count in pop")
	t.check(r[CA.R_KIT] == [A.LIGHT_TANK, 1, A.SHELLS, 0] and army.qual[u] == 1, "vehicle kit taken")
	t.check(int(r[CA.R_GRAD]) == NOW + B.CREW_TICKS, "crew training is CREW_TICKS")
	t.check(army.kind[u] == "light_tank", "vehicle row")
	var e2: String = CA.recruit(c, army, 0, BID, "cannon", 1, NOW)
	t.check(e2 == "", "a cannon at the barracks (%s)" % e2)
	t.check(c.agents.size() == n0 - 6 and CA.population(c) == pop0, "gun crew of three, pop unchanged")
	# Save round trip keeps kit and crew.
	var d: Dictionary = c.mil.to_dict()
	var m2 = CA.load_from(JSON.parse_string(JSON.stringify(d)))
	t.check(m2 != null and m2.heads() == 6 and JSON.stringify(m2.to_dict()) == JSON.stringify(d), "mil with crews round-trips")
	t.check(m2 != null and m2.canonical() == c.mil.canonical(), "mil hash words equal after the round trip")
	# Discharge: the whole crew and the kit come back.
	t.check(CA.discharge(c, army, [u]) == "", "discharge the tank")
	t.check(c.agents.size() == n0 - 3 and c.arms.count(A.LIGHT_TANK, 1) == 1, "crew and tank back")

func test_barracks_arms_crew_bail_out(t) -> void:
	var c = _colony(12)
	var army := FakeArmy.new()
	c.arms.add(A.LIGHT_TANK, 0, 1)
	c.arms.add(A.SHELLS, 0, 1)
	t.check(CA.recruit(c, army, 0, DEPOT, "light_tank", 1, NOW) == "", "recruit a tank")
	var u: int = _new_units(army, {})[0]
	var pop0: int = CA.population(c)
	var fac := AD.player_faction(0)
	army.x[u] = 5000
	army.y[u] = 6000
	var sq: int = army.squad[u]
	# The row dies: the crew waits for the army's bail-out record.
	CA.on_unit_dead(c, u)
	army.kill(u)
	t.check(c.mil != null and c.mil.bail_wait.has(u), "crew waits for the bail-out")
	t.check(CA.population(c) == pop0, "waiting crew still counts in pop")
	var before: Dictionary = army.live_.duplicate()
	# Two of three got out ([tick, faction, squad, kind, x, y, crew, row]); a foreign record is ignored.
	var recs := PackedInt32Array([NOW, fac + 7, -1, 0, 1, 1, 3, u, NOW, fac, sq, 0, 5000, 6000, 2, u])
	CA.bail_out(c, army, recs, 0, NOW + 1)
	var out: Array = _new_units(army, before)
	t.check(out.size() == 2, "two troopers bailed out (%d)" % out.size())
	t.check(CA.population(c) == pop0 - 1, "the third died with the tank")
	t.check(c.mil.bail_wait.is_empty(), "nothing left waiting")
	for v in out:
		t.check(army.kind[v] == "trooper" and army.x[v] == 5000 and army.y[v] == 6000, "trooper where the tank died")
		t.check(army.hp[v] == army.hpmax[v] * B.BAIL_HP_PCT / 100, "at 30 % hp")
		t.check(army.squad[v] == sq and int(_rec(c, v)[CA.R_CLS]) == B.cls_index("trooper"), "same squad, trooper record")
		t.check((_rec(c, v)[CA.R_KIT] as Array).is_empty() and int(_rec(c, v)[CA.R_GRAD]) == -1, "no kit, trained")
	# No record at all: the whole crew is lost.
	c.arms.add(A.LIGHT_TANK, 0, 1)
	c.arms.add(A.SHELLS, 0, 1)
	before = army.live_.duplicate()
	t.check(CA.recruit(c, army, 0, DEPOT, "light_tank", 1, NOW) == "", "a second tank")
	var u2: int = _new_units(army, before)[0]
	var pop1: int = CA.population(c)
	CA.on_unit_dead(c, u2)
	army.kill(u2)
	CA.bail_out(c, army, PackedInt32Array(), 0, NOW + 2)
	t.check(CA.population(c) == pop1 - 3 and c.mil.bail_wait.is_empty(), "no record: the crew died with it")

# --- The colony's armoury and market --------------------------------------------------------------------------------

func test_barracks_arms_market_slow_tick_from_colony(t) -> void:
	var s = _sim()
	var c = s.colony
	t.check(c.arms != null and c.arms_market != null and c.arms_market.host != null, "a colony has an armoury and a market")
	var mk = c.arms_market
	mk.crafts_override = {"smithy": [{"out": A.BOW, "arms": true, "n": 1, "in": [[0, 1]], "ticks": 100, "tech": ""}]}
	var day: int = MarketScr.day_of(c.tick)
	var rid: int = mk.post(A.BOW, 2, day + 1)
	t.check(rid >= 0 and mk.requests_n() == 1, "post a request through the colony's host (%d)" % rid)
	var due: int = (day + 1) * MarketScr.DAY + MarketScr.DAY - 1
	var t_on: int = (due / MarketScr.SLOW_TICKS + 1) * MarketScr.SLOW_TICKS + MarketScr.SLOW_PHASE
	CA.arms_tick(c, t_on + 1, s.army)
	t.check(mk.requests_n() == 1, "off-phase ticks do nothing")
	# The Sim's own pass at a slow-phase tick past the due day drops the expired request.
	s.tick = t_on
	s._arms_tick()
	t.check(mk.requests_n() == 0, "the Sim ran the colony market's slow tick (request expired)")

func test_barracks_arms_save_load_and_old_saves(t) -> void:
	var s = _sim()
	var c = s.colony
	var h0: String = c.canonical()
	var d0: Dictionary = c.to_dict()
	t.check(not d0.has("arms") and not d0.has("arms_market"), "an unused armoury / market is not saved")
	t.check(not c.canonical_keys().has("arms") and not c.canonical_keys().has("arms_market"), "nor hashed")
	c.arms.add(A.BOW, 2, 3)
	c.arms.add(A.SHOT, 0, 40)
	c.arms_market.crafts_override = {"smithy": [{"out": A.BOW, "arms": true, "n": 1, "in": [[0, 1]], "ticks": 100, "tech": ""}]}
	var rid: int = c.arms_market.post(A.BOW, 4, MarketScr.day_of(c.tick) + 3)
	t.check(rid >= 0, "a market request")
	var d: Dictionary = c.to_dict()
	t.check(d.has("arms") and d.has("arms_market"), "both keys saved once used")
	var ks: Array = d.keys()
	ks.sort()
	t.check(c.canonical_keys() == PackedStringArray(ks), "canonical_keys == the saved keys")
	t.check(c.canonical_part("arms") == JSON.stringify(d.arms, "", true), "arms hash part == its saved form")
	t.check(c.canonical_part("arms_market") == JSON.stringify(d.arms_market, "", true), "market hash part == its saved form")
	t.check(c.canonical() != h0, "the colony hash covers the armoury")
	var c2 = _sim().colony
	c2.from_dict(JSON.parse_string(JSON.stringify(d)))
	t.check(c2.arms.count(A.BOW, 2) == 3 and c2.arms.total(A.SHOT) == 40, "armoury loads back")
	t.check(c2.arms_market.requests_n() == 1 and c2.arms_market.request_open(rid), "market loads back")
	t.check(c2.arms_market.host == c2.arms_host and c2.arms_host.col() == c2, "loaded market talks to its own colony")
	t.check(c2.canonical() == c.canonical(), "hash equal after the round trip")
	# Old save: no keys -> empty armoury and market (objects, not null).
	d.erase("arms")
	d.erase("arms_market")
	c2.from_dict(JSON.parse_string(JSON.stringify(d)))
	t.check(c2.arms != null and c2.arms.is_empty(), "an old save loads an empty armoury")
	t.check(c2.arms_market != null and c2.arms_market.is_empty() and c2.arms_market.host != null, "and an empty market")
	t.check(not c2.canonical_keys().has("arms") and not c2.to_dict().has("arms_market"), "still unsaved / unhashed")
