extends RefCounted
## PvP relations core tests (stage 5 army, wave 0 lane army-pvp-core): the hostility matrix, the host toggle
## (Peaceful forces it off, OFF->ON notice), new-colony protection and its early end (with the retaliation
## exception), the offline shield (exact grace and return-window ticks), theft per assault, Chill immunity and
## knock-outs, Hard elimination and restart, the same commands = the same hash, the empty state hashes and saves
## nothing, and a save round trip through JSON. Pure sim objects, no World: each test is fast.

const Defs = preload("res://sim/defs.gd")
const AD = preload("res://sim/army/army_defs.gd")
const Relations = preload("res://sim/army/relations.gd")

const DAY := Defs.DAY_TICKS
const CHILL := Defs.Difficulty.CHILL
const HARD := Defs.Difficulty.HARD
const PEACEFUL := Defs.Difficulty.PEACEFUL
const P := Relations.PROTECTION_TICKS
const GRACE := Relations.OFFLINE_GRACE_TICKS
const BACK := Relations.RETURN_WINDOW_TICKS

# --- Helpers --------------------------------------------------------------------------------------------

## n colonies founded at tick 0 (protection over at P), PvP on.
static func _world(diff: int, n: int, pvp := true):
	var r = Relations.new()
	r.setup(diff, pvp)
	for p in n:
		r.colony_founded(p, 0)
	return r

static func _fac(pid: int) -> int:
	return AD.player_faction(pid)

## A scripted 4-player war: joins, a protected attacker, retaliation, theft, a disconnect and a reconnect, a
## toggle off/on and a Chill defeat. Every call is a tick-stamped command or a damage-time call.
static func _script(r, jitter := 0) -> void:
	r.setup(CHILL, true)
	r.colony_founded(0, 0)
	r.colony_founded(1, 0)
	r.colony_founded(2, DAY)
	r.colony_founded(3, DAY + 7)
	var t := P + 100
	r.pvp_hit(0, 1, t)
	r.pvp_hit(1, 0, t + 3)
	r.rob(0, 1, 5000, 300, t + 10)
	r.rob(0, 1, 5000, 300, t + 40 + jitter)
	r.pvp_hit(2, 0, t + 50)                 # 2 is protected: its attack ends its protection
	r.set_presence(3, false, t + 60)
	r.pvp_hit(0, 3, t + 60 + GRACE)          # shield up: refused, nothing recorded
	r.set_presence(3, true, t + 60 + GRACE + 500)
	r.set_pvp(false, -1, t + 9000)
	r.set_pvp(true, 0, t + 9100)
	r.building_lost(0, 1, false, true, 3, t + 9100 + DAY)

static func _json(d: Dictionary) -> Dictionary:
	return JSON.parse_string(JSON.stringify(d))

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

# --- Hostility and the toggle ---------------------------------------------------------------------------

func test_army_pvp_hostility_matrix(t) -> void:
	var r = _world(CHILL, 3)
	var at := P
	t.check(r.war(at), "two colonies + PvP on (default) = war")
	t.check(Relations.PVP_DEFAULT == true, "PvP defaults to ON")
	for a in 3:
		for b in 3:
			t.check(r.hostile(_fac(a), _fac(b), at) == (a != b), "players %d vs %d hostile iff different" % [a, b])
	t.check(r.hostile(AD.Faction.BANDIT, _fac(1), at) and r.hostile(_fac(1), AD.Faction.BEAST, at),
		"bandits and beasts stay hostile to players")
	t.check(not r.hostile(AD.Faction.BANDIT, AD.Faction.BANDIT, at), "a faction is never hostile to itself")
	t.check(r.hostile(_fac(0), _fac(4), at) == false, "an unfounded slot is not a target")
	var off = _world(CHILL, 3, false)
	t.check(not off.war(at) and not off.hostile(_fac(0), _fac(1), at), "PvP off: players never hostile (today)")
	t.check(off.hostile(AD.Faction.BANDIT, _fac(0), at), "PvP off: bandits still hostile")

func test_army_pvp_peaceful_forces_off(t) -> void:
	var r = _world(PEACEFUL, 2, true)
	t.check(not r.pvp_on() and not r.war(P * 5), "Peaceful: PvP forced off even with the setting on")
	t.check(r.set_pvp(true, -1, 10) == "" and not r.pvp_on(), "turning it on stays off on Peaceful")
	t.check(not r.can_damage(0, 1, P * 5) and not r.pvp_hit(0, 1, P * 5), "Peaceful: no PvP damage")
	t.check(r.canonical().is_empty(), "Peaceful two-colony world hashes nothing")
	# Leaving Peaceful with the setting on = OFF->ON: one day of notice.
	var at := P * 3
	r.set_difficulty(CHILL, at)
	t.check(r.pvp_on() and not r.war(at + Relations.NOTICE_TICKS - 1), "notice: no war the tick before it ends")
	t.check(r.war(at + Relations.NOTICE_TICKS), "notice over: war on the exact tick")
	r.set_difficulty(PEACEFUL, at + DAY * 2)
	t.check(not r.war(at + DAY * 3), "back to Peaceful: off again")

func test_army_pvp_toggle_host_only_and_notice(t) -> void:
	var r = _world(CHILL, 2)
	t.check(r.set_pvp(false, 1, P) != "" and r.pvp_on(), "a non-host player cannot switch PvP")
	t.check(r.set_pvp(false, -1, P) == "" and not r.war(P), "host SYS switches it off")
	var on_at := P + 500
	t.check(r.set_pvp(true, 0, on_at) == "", "host pid 0 switches it on")
	t.check(r.notice_left(on_at) == Relations.NOTICE_TICKS, "OFF->ON re-arms a 1-day notice")
	t.check(not r.can_damage(0, 1, on_at + DAY - 1), "no damage on the last notice tick")
	t.check(r.can_damage(0, 1, on_at + DAY), "damage allowed on the first tick after the notice")
	r.set_pvp(true, -1, on_at + 5)
	t.check(r.notice_left(on_at + 5) == DAY - 5, "ON->ON does not re-arm the notice")

# --- Protection ---------------------------------------------------------------------------------------

func test_army_pvp_protection_window_edges(t) -> void:
	var r = _world(CHILL, 2)
	t.check(Relations.PROTECTION_TICKS == 2 * DAY, "protection = 2 in-game days")
	t.check(r.protected(1, P - 1) and not r.can_damage(0, 1, P - 1), "protected on the last tick")
	t.check(not r.pvp_hit(0, 1, P - 1), "a hit applied on the last protected tick does not land")
	t.check(r.protected_left(1, P - 1) == 1, "one tick of protection left")
	t.check(not r.protected(1, P) and r.can_damage(0, 1, P), "protection over on the exact tick")
	t.check(r.pvp_hit(0, 1, P), "a hit on the first unprotected tick lands")
	t.check(r.can_rob(0, 1, P) and not r.can_rob(0, 1, P - 1), "theft follows protection")

func test_army_pvp_protected_attacker_loses_protection(t) -> void:
	var r = _world(CHILL, 2)
	r.colony_founded(2, DAY)                     # protected until 3 DAY
	var at := P + 10
	t.check(r.protected(2, at) and not r.can_damage(0, 2, at), "the newcomer is protected")
	t.check(r.pvp_hit(2, 0, at), "a protected colony's hit on an unprotected player lands")
	t.check(not r.protected(2, at) and r.can_damage(0, 2, at), "its protection ended that same tick")
	# A protected attacker hitting a protected victim: the attacker loses it, the victim keeps it, no damage.
	var q = _world(CHILL, 0)
	q.colony_founded(0, 0)
	q.colony_founded(1, 100)
	t.check(not q.pvp_hit(0, 1, 50 + 100), "hit on a protected colony does not land")
	t.check(not q.protected(0, 150) and q.protected(1, 150), "attacker unprotected, victim still protected")

func test_army_pvp_retaliation_keeps_protection(t) -> void:
	var r = _world(CHILL, 2)
	r.colony_founded(2, DAY)                     # protected until 3 DAY
	var at := P + 10
	t.check(not r.pvp_hit(0, 2, at), "attack on the protected colony is refused")
	var w := Relations.RETALIATE_TICKS
	t.check(r.pvp_hit(2, 0, at + w), "the protected colony fires back (lands: 0 is unprotected)")
	t.check(r.protected(2, at + w), "self-defence within the window keeps its protection")
	t.check(r.pvp_hit(2, 0, at + w + 1) and not r.protected(2, at + w + 1), "one tick past the window = an attack")

# --- Offline shield -----------------------------------------------------------------------------------

func test_army_pvp_offline_shield_grace_edges(t) -> void:
	var r = _world(CHILL, 2)
	var off := P + 1000
	r.set_presence(1, false, off)
	t.check(Relations.OFFLINE_GRACE_TICKS == 5 * 60 * 30 and Relations.RETURN_WINDOW_TICKS == 2 * 60 * 30,
		"grace 5 minutes, return window 2 minutes (ticks at 1x)")
	t.check(r.shield_state(1, off) == 1 and not r.shielded(1, off + GRACE - 1), "grace: not shielded yet")
	t.check(r.can_damage(0, 1, off + GRACE - 1) and r.can_rob(0, 1, off + GRACE - 1), "attackable during the grace")
	t.check(r.shielded(1, off + GRACE) and r.shield_state(1, off + GRACE) == 2, "shield up on the exact grace tick")
	t.check(not r.can_damage(0, 1, off + GRACE) and not r.pvp_hit(0, 1, off + GRACE), "no PvP damage once shielded")
	t.check(r.rob(0, 1, 1000, 50, off + GRACE) == 0, "no theft once shielded")
	t.check(not r.pvp_hit(1, 0, off + GRACE) and not r.hostile(_fac(0), _fac(1), off + GRACE),
		"a shielded colony is out of PvP both ways")
	t.check(r.may_target(AD.Faction.BANDIT, _fac(1), off + GRACE) and r.hostile(AD.Faction.BEAST, _fac(1), off + GRACE),
		"bandit and creature raids still hit a shielded colony (reduced strength lives in raids.gd)")

func test_army_pvp_return_window_edges(t) -> void:
	var r = _world(CHILL, 2)
	var off := P + 1000
	r.set_presence(1, false, off)
	var back := off + GRACE + 777
	r.set_presence(1, true, back)
	t.check(r.shield_state(1, back) == 3 and r.shielded(1, back + BACK - 1), "return window: shielded on its last tick")
	t.check(not r.shielded(1, back + BACK) and r.can_damage(0, 1, back + BACK), "shield drops on the exact tick")
	# Reconnect inside the grace: no shield and no return window.
	var q = _world(CHILL, 2)
	q.set_presence(1, false, off)
	q.set_presence(1, true, off + GRACE - 1)
	t.check(not q.shielded(1, off + GRACE - 1) and not q.shielded(1, off + GRACE), "back inside the grace: no shield")
	# Reconnect on the exact grace tick: the shield had started, so the return window applies.
	var s = _world(CHILL, 2)
	s.set_presence(1, false, off)
	s.set_presence(1, true, off + GRACE)
	t.check(s.shielded(1, off + GRACE + BACK - 1) and not s.shielded(1, off + GRACE + BACK),
		"back on the grace tick: full return window")
	# Dropping again inside the return window keeps the window running.
	s.set_presence(1, false, off + GRACE + 10)
	t.check(s.shielded(1, off + GRACE + 11), "a second drop inside the return window stays shielded")

# --- Theft, Chill and Hard ------------------------------------------------------------------------------

func test_army_pvp_theft_cap_per_assault(t) -> void:
	for diff in [CHILL, HARD]:
		var r = _world(diff, 2)
		var at := P
		t.check(r.theft_cap(1000) == 100, "cap = 10 %% of stock (diff %d)" % diff)
		t.check(r.rob(0, 1, 1000, 70, at) == 70, "first haul within the cap")
		t.check(r.rob(0, 1, 930, 70, at + 5) == 30, "second haul stops at 10 % of the stock at assault start")
		t.check(r.rob(0, 1, 900, 70, at + 5 + Relations.ASSAULT_GAP_TICKS) == 0, "same assault on the exact gap tick")
		var nxt := at + 5 + 2 * Relations.ASSAULT_GAP_TICKS + 1
		t.check(r.rob(0, 1, 900, 500, nxt) == 90, "a new assault after the gap: 10 % of the new stock")
		t.check(r.rob(1, 0, 1000, 500, nxt) == 100, "caps are per attacker/victim pair")
		t.check(r.rob(0, 0, 1000, 500, nxt) == 0, "never from yourself")

func test_army_pvp_chill_immunity_and_knockouts(t) -> void:
	var r = _world(CHILL, 2)
	var at := P
	t.check(r.building_damage(0, 1, true, 10, 500, at) == 0, "Chill: the HQ takes no PvP damage")
	t.check(r.building_damage(0, 1, false, 4, 500, at) == 500, "Chill: a building takes damage while 4 others stand")
	t.check(r.building_damage(0, 1, false, 3, 500, at) == 0, "Chill: the last 3 buildings are immune")
	t.check(not r.may_kill(0, 1), "Chill: soldiers are knocked out, not killed")
	t.check(r.building_lost(0, 1, false, true, 3, at) and r.protected(1, at) and r.protected(1, at + P - 1)
		and not r.protected(1, at + P), "Chill defeat: a fresh 2-day protection")
	t.check(r.defeats(1) == 1 and not r.eliminated(1), "Chill never eliminates")
	t.check(not r.building_lost(0, 1, false, true, 2, at + 5), "no second defeat while re-protected")
	t.check(r.building_damage(0, 1, false, 9, 500, at + 5) == 0, "re-protected colony takes no damage")
	var h = _world(HARD, 2)
	t.check(h.building_damage(0, 1, true, 0, 500, at) == 500 and h.may_kill(0, 1), "Hard: HQ and soldiers can fall")

func test_army_pvp_hard_elimination_and_restart(t) -> void:
	var r = _world(HARD, 3)
	var at := P + 50
	t.check(not r.building_lost(0, 1, false, true, 0, at), "HQ still standing: not eliminated")
	t.check(not r.building_lost(0, 1, true, false, 1, at), "a building left: not eliminated")
	t.check(r.building_lost(0, 1, true, false, 0, at + 1), "no HQ, no buildings: eliminated")
	t.check(r.eliminated(1) and not r.live(1) and r.killer(1) == 0, "eliminated, killer recorded")
	t.check(not r.can_damage(0, 1, at + 2) and not r.hostile(_fac(0), _fac(1), at + 2), "nothing left to fight")
	t.check(r.restart_count() == 1 and r.take_restarts() == PackedInt32Array([1]) and r.restart_count() == 0,
		"one restart request, taken once")
	t.check(Relations.elim_loot(1000) == 250 and Relations.elim_loot(100000) == Relations.ELIM_LOOT_MAX,
		"one-off killer loot is capped")
	var re := at + 100
	r.colony_founded(1, re)
	t.check(r.live(1) and r.protected(1, re + P - 1) and not r.protected(1, re + P), "restart: fresh 2-day protection")
	t.check(r.killer(1) == -1 and r.defeats(1) == 1, "restart clears the killer, keeps the defeat count")
	var c = _world(CHILL, 2)
	t.check(not c.check_eliminated(1, false, 0, 0, at), "Chill: no elimination")

# --- Determinism, hash and save -------------------------------------------------------------------------

func test_army_pvp_same_commands_same_hash(t) -> void:
	var a = Relations.new()
	var b = Relations.new()
	_script(a)
	_script(b)
	t.check(not a.canonical().is_empty(), "a war world hashes its PvP state")
	t.check(a.canonical() == b.canonical(), "same commands, same hash words")
	t.check(hash(a.canonical()) == hash(b.canonical()), "same hash")
	var c = Relations.new()
	_script(c, 1)
	t.check(a.canonical() != c.canonical(), "one theft one tick later changes the hash")

func test_army_pvp_empty_state_adds_nothing(t) -> void:
	var sp = _world(CHILL, 1)
	sp.set_presence(0, false, 10)
	sp.set_presence(0, true, 20)
	t.check(sp.canonical().is_empty() and sp.to_dict().is_empty() and sp.is_empty(), "single player: no hash, no save")
	t.check(not sp.war(P * 9) and sp.matrix_key(P * 9) == 0, "single player: no war, key 0")
	var off = _world(CHILL, 3, false)
	t.check(off.canonical().is_empty(), "PvP off from the start: hash unchanged")
	t.check(not off.to_dict().is_empty(), "PvP off multiplayer still saves its timers (optional key)")
	var fresh = Relations.new()
	t.check(fresh.canonical().is_empty() and fresh.to_dict().is_empty(), "fresh state: nothing")
	# Absent save key + ensure_colony rebuilds the unsaved single-colony state exactly.
	var re = Relations.new()
	re.from_dict({})
	re.ensure_colony(0, 0)
	re.colony_founded(1, 500)
	var direct = _world(CHILL, 1)
	direct.colony_founded(1, 500)
	t.check(re.canonical() == direct.canonical() and not re.canonical().is_empty(),
		"join snapshot without the key + ensure_colony = the host's state")

func test_army_pvp_save_round_trip(t) -> void:
	var a = Relations.new()
	_script(a)
	var d: Dictionary = a.to_dict()
	t.check(not d.is_empty() and not _has_float(d), "save is plain ints")
	var b = Relations.new()
	b.from_dict(_json(d))
	t.check(b.canonical() == a.canonical(), "JSON round trip: same hash words")
	t.check(_json(b.to_dict()) == _json(d), "JSON round trip: same save")
	var at := P + 100 + 9100 + DAY + 3          # past the script's re-armed notice: war is on
	t.check(a.war(at) and b.war(at), "loaded state is at war at the probe tick")
	for tt in [at, at + 1, at + GRACE, at + P]:
		for x in 4:
			for y in 4:
				if a.can_damage(x, y, tt) != b.can_damage(x, y, tt):
					t.check(false, "can_damage(%d, %d, %d) differs after load" % [x, y, tt])
					return
	var ha: bool = a.pvp_hit(0, 2, at)
	var hb: bool = b.pvp_hit(0, 2, at)
	t.check(ha and hb and a.canonical() == b.canonical(), "a hit lands the same on both and they stay equal")

func test_army_pvp_matrix_key_edges(t) -> void:
	var r = _world(CHILL, 2)
	t.check(r.matrix_key(P - 1) != r.matrix_key(P), "key changes when protection ends")
	t.check(r.matrix_key(P) == r.matrix_key(P + 77), "key steady between edges")
	r.set_presence(1, false, P + 100)
	t.check(r.matrix_key(P + 100 + GRACE - 1) != r.matrix_key(P + 100 + GRACE), "key changes when the shield rises")
	r.set_pvp(false, -1, P + 200)
	t.check(r.matrix_key(P + 300) == 0, "PvP off: key 0")
	t.check(AD.faction_pid(_fac(3)) == 3 and AD.faction_pid(AD.Faction.BANDIT) == -1, "faction <-> pid mapping")
