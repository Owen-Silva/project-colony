extends RefCounted
## PvP relations core (stage 5 army, wave 0 lane army-pvp-core): who is hostile to whom, the host's PvP toggle
## (default ON, forced OFF on Peaceful, OFF->ON re-arms a 1-day notice), new-colony protection (2 in-game days,
## ends early when that colony's soldiers attack another player, a defeated colony gets it again), the offline
## shield (5-minute grace after a disconnect, 2-minute return window after reconnecting), the damage-time query
## "can A damage / rob B at tick T", the 10 % per-assault theft cap, Chill immunity (HQ + the last 3 buildings,
## soldiers knocked out, never killed) and Hard elimination with a restart request. Model: research/army-plan.md
## s4 "PvP rules" and s7 (DECIDED 2026-12-10). Integers only, tick-stamped, pids ascending, no RNG, no Dictionary
## iteration. Self-contained: nothing in the sim calls it until wave 1 wires it.
##
## Cost: there is NO tick(). Every query is O(1) on flat PackedInt64Arrays sized at _init (6 colony slots and a
## 6 x 6 pair table); no query allocates. With PvP off or fewer than two colonies, `war(t)` is one bool read and
## every other query returns at its first line, so the wiring may call `pvp_hit` from the damage path for free.
##
## Units: ticks (30 per second at 1x). "Real" minutes are sim ticks at 1x (the sim never reads the wall clock);
## the presence commands are stamped by the host so every peer flips the shield on the same tick.
##
## ---------------------------------------------------------------------------------------------------------
## HOOKS FOR WAVE 1 (army-wire-sim / army-pvp / mp-net-int / colony lanes). Nothing below is wired yet; the
## fenced files (sim/sim.gd, sim/commands.gd, sim/army/*.gd, sim/families.gd, net/*) need these edits:
##  H1 sim.gd _reset_survival() (~379): `relations = Relations.new(); relations.setup(difficulty, pvp_setting)`
##     (pvp_setting from the lobby, default true). In single player nothing else happens: one colony = inactive.
##  H2 sim.gd add_player() (MP_CONTRACT `add_player`) and the pid-0 colony start, at founding: `relations.
##     colony_founded(pid, tick)` (starts the 2-day protection). Wire together with H13's ensure_colony on load.
##     From two colonies on, relations SAVES (is_empty false) but does NOT hash: colony_founded never flips the
##     hash gate; only a recorded PvP event does (see "Hash gate" below).
##  H3 army.gd hostility (army.gd ~645, ~702, ~727, ~1354; combat.gd _mk_hos/_mk_hosm ~80-95, which build HOS
##     from AD.hostile): HOS/HOSM become per-army instance tables rebuilt from `relations.hostile(a, b, t)` when
##     `relations.matrix_key(t)` changes (compare once per army.tick; the key only changes on a toggle, a
##     difficulty change, the notice ending, a shield/protection edge or a found/eliminate). One function, one
##     place: combat targeting, turret targeting (defences.gd), order validation (orders_army.gd), raid loot and
##     wall gates (walls.gd blocks_move) all read the same table. AD.hostile stays the non-player rule. Auto-
##     acquisition (_think ~614-680, hero_target ~1354) also skips v when not `relations.may_target(fu, fv, t)`
##     (protected / shielded colonies are not picked; one-way, so a protected colony still defends itself).
##  H4 army.gd _strikes() (~1093) and damage() (~1341), at DAMAGE APPLICATION (never at order time): when both
##     factions are players (AD.faction_pid >= 0, different pids) call `relations.pvp_hit(att_pid, vic_pid, now)`
##     and apply the hit only when it returns true. Same for defences.gd turret shots. FLIPS the hash gate (any
##     call past the war check, landed or not). Never call it for targeting: use may_target / can_damage there.
##  H5 army.gd _can_finish() (~722): a downed player soldier hit by another player's unit is finished only when
##     `relations.may_kill(att_pid, vic_pid)` (false on Chill: knocked out, not killed).
##  H6 building HP damage by a player squad (army-defences / army-walls-wire): `dmg = relations.building_damage(
##     att_pid, vic_pid, is_hq, others_left, dmg, t)` (calls pvp_hit: FLIPS the hash gate); when the building
##     falls: `relations.building_lost(att_pid, vic_pid, is_hq, hq_left, others_left_after, t)` (FLIPS on a Chill
##     defeat or a Hard elimination). A true result on Chill means "defeated": also call `raids.reprotect(vic_pid,
##     t)` (raids.gd H11) and log it. Walls (walls.gd damage_by): before `walls.damage_by(tx, ty, milli, att_fac)`
##     on another player's piece call `relations.pvp_hit(att_pid, owner_pid, t)` and skip the damage when false
##     (FLIPS); set `walls.shield_mask = relations.shield_mask(t)` whenever matrix_key(t) changes (same compare as
##     H3) and right after load, before army.tick. shield_mask() is a pure query and never flips anything.
##  H6b (wire-d5, WIRED): colony buildings: Sim._rel_siege (every 30 ticks while war and army.live != 0) hits the
##     nearest non-crate building by building_damage(att, vic, false, buildings.size(), standing men *
##     BLD_DMG_PER_MAN, t); the damage lives in `bdmg` (saved as the optional "bdmg" key, hashed after the other
##     words, both only while non-empty); at building_hp(kind) the building falls and building_lost() runs (Chill:
##     others_left_after = buildings.size(); Hard: buildings.size() - 1, the crate never falls) -> Sim._rel_defeated.
##  H7 theft in assaults (army-raids-wire, sim/army/raids.gd loot path + sim/colony.gd stock removal): a player
##     squad looting a storage or depot takes `got = relations.rob(att_pid, vic_pid, stock_now, want, t)` and
##     moves exactly `got` (FLIPS the hash gate once past can_rob, even when got is 0). Bandit raids keep their
##     own cap (raids.gd LOOT_CAP_PCT), never this function. UI previews use can_rob / theft_cap (pure).
##  H8 sim.gd _apply() "player_online"/"player_offline" (~699, SYS, stamped by the host): also call
##     `relations.set_presence(pid, online, tick)` and `raids.set_presence(pid, online, tick)` (raids.gd H4).
##     Bandit/creature raids on a shielded colony use raids.gd's reduced strength (OFFLINE_RAID_BP), not this file.
##  H9 sim/commands.gd: WORLD scope "pvp" {on: bool} (host only); sim.gd _apply: `relations.set_pvp(bool(on),
##     int(cmd.by), tick)` (returns "" or the refusal); "difficulty" (~635) and _set_difficulty (~711): also
##     `relations.set_difficulty(v, tick)` (Peaceful forces PvP off).
##  H10 net lobby (net/session.gd start_host ~130 / _open_world ~162, the lobby settings dict): the host-only
##     setting key "pvp" (default true) is passed to H1 and shown in the lobby; MP_CONTRACT.md gets the row.
##  H11 colony restart (sim.gd step, after army.tick): only when `relations.restart_count() > 0`: for each pid in
##     `relations.take_restarts()`: found a fresh starter colony at `pick_landing(pid)` (name/username locked),
##     then `relations.colony_founded(pid, tick)` (fresh 2-day protection) and `raids.set_colony(...)`; credit
##     `relations.elim_loot(stock)` of the old stock once to `relations.killer(pid)` (when >= 0). The world is
##     already hashed here (the elimination flipped the gate; it stays flipped after take_restarts).
##  H12 colony state for Hard elimination: H6's building_lost() eliminates on Hard when hq_left is false and
##     others_left_after == 0. Any other path that removes a player's last building (fire, decay) calls
##     `relations.check_eliminated(pid, hq_left, others_left, -1, t)` (FLIPS the hash gate when it eliminates).
##  H13 save/hash (sim.gd to_dict ~1845, from_dict ~1901, state_array ~1787) and the join snapshot (mp-net-int):
##     `d["relations"] = relations.to_dict()` only when non-empty; `relations.from_dict(d.get("relations", {}))`
##     (absent = fresh), then `relations.ensure_colony(p.pid, p.joined)` for every player (rebuilds the unsaved
##     single-colony state; never flips the gate); state_array appends `relations.canonical()` only when it is
##     non-empty (empty until `hashed()`, i.e. until the first recorded PvP event: peace, PvP-off, single-player
##     and "two colonies, nobody fought" hashes unchanged). The save keeps the timers of any multiplayer world
##     and the gate flag ("seen"; absent in older dicts = false), so a load is exact. No version bump.
##     Hash gate flips ONLY in: pvp_hit (H4, H6 walls), building_damage (H6), rob (H7), building_lost / reprotect
##     (H6 Chill defeat), check_eliminated (H6 Hard, H12). Never in: setup, set_pvp, set_difficulty,
##     colony_founded, ensure_colony, remove_colony, set_presence, or any query (hostile, may_target, can_damage,
##     can_rob, pair_war, shield_mask, matrix_key, protected, shielded, war, theft_cap, may_kill, retaliating).
##  H14 orders (orders_army.gd on lane/army-orders): a player squad picks a player target only while
##     `orders.pvp_intent(sq)`; relations does not read orders (H4 gates damage, intent gates targeting).
##  H16 pacts (PROTO 9): sim.gd _apply "pact" -> `pact(from, to, op, kind, tick)`; _rel_sync calls `pact_tick(tick)`
##     (offers that ran out, notices served) before matrix_key, and sets every walls layer's friend_mask / shut_mask.
##     A pact gates pair_war(), so damage, targeting, theft and sieges all stop with it. State is `pacts`, [] until
##     the first offer: saved and hashed only while something stands, as its own words (never through hashed()).
##  H15 view (read only): `protected_left(pid, t)`, `shield_state(pid, t)`, `war(t)`, `notice_left(t)` for the
##     shield badge with time left over each colony and the lobby/HUD PvP line.
## ---------------------------------------------------------------------------------------------------------

const Defs = preload("res://sim/defs.gd")
const AD = preload("res://sim/army/army_defs.gd")

const DAY := Defs.DAY_TICKS
const TPS := AD.TPS
const PLAYERS := AD.PLAYERS_MAX            # colony slots, pid 0..5
const PAIRS := PLAYERS * PLAYERS

# --- Tunables (decided 2026-12-10, research/army-plan.md s7) ------------------------------------------------
const PVP_DEFAULT := true
const PROTECTION_TICKS := 2 * DAY          # new / defeated / restarted colony
const NOTICE_TICKS := DAY                  # PvP switched OFF->ON: no PvP damage for one day
const OFFLINE_GRACE_TICKS := 5 * 60 * TPS  # == raids.gd OFFLINE_GRACE_TICKS
const RETURN_WINDOW_TICKS := 2 * 60 * TPS  # == raids.gd RETURN_WINDOW_TICKS
const RETALIATE_TICKS := 60 * TPS          # hitting someone who hit you this recently is defence, not attack
const THEFT_CAP_PCT := [0, 10, 10]         # per assault, by difficulty (Peaceful has no PvP)
const ASSAULT_GAP_TICKS := 60 * TPS        # no theft by A from B for this long = the next theft is a new assault
const CHILL_KEEP := 3                      # Chill: the HQ and the last 3 other buildings cannot be damaged
const ELIM_LOOT_PCT := 25                  # Hard: one-off share of an eliminated colony's stock to the killer
const ELIM_LOOT_MAX := 500
## H6b (wire-d5): colony buildings carry no hit points of their own; a PvP siege (Sim._rel_siege) wears them down by
## BLD_DMG_PER_MAN per standing man per 30-tick pass until building_hp(kind): the def's "hp", else BLD_HP_PER_COST
## per good of its cost, never under BLD_HP_MIN.
const BLD_HP_PER_COST := 4
const BLD_HP_MIN := 100
const BLD_DMG_PER_MAN := 4
const BLD_SHIFT := 32                      # bdmg key = (pid << BLD_SHIFT) | building id

# Pacts (pacts-a1): peace = no harm; ally = no harm and gates open to each other.
const PACT_NONE := 0
const PACT_PEACE := 1
const PACT_ALLY := 2
const PACT_KINDS := ["", "peace", "ally"]
const PACT_OPS := ["offer", "accept", "decline", "withdraw", "break"]
const PACT_OFFER_TICKS := DAY              # an open offer runs out after this long
const PACT_NOTICE_TICKS := DAY             # a broken pact still holds this long
const PACT_MARK := 0x50414354              # first hash word of the pact block
const CAME_MARK := 0x43414d45              # first hash word of the block for soldiers from orbit

const NEVER := 1 << 50                     # "no event": a power of two, exact after a JSON round trip
const VERSION := 1

# Colony slot fields (flat, stride K_N, one slot per pid).
enum { K_ON, K_FOUNDED, K_PROT_UNTIL, K_ONLINE, K_OFF_SINCE, K_BACK_UNTIL, K_ELIM, K_KILLER, K_DEFEATS, K_N }
# Pair fields (flat, stride P_N, row = att * PLAYERS + vic).
enum { P_LAST_HIT, P_AS_LAST, P_AS_BASE, P_AS_TAKEN, P_N }
# Pact fields (flat, stride S_N, row = a * PLAYERS + b). S_KIND, S_END (0 = no notice) and S_BY (who broke it) live in
# the row with a < b; S_OFFER and S_UNTIL are a's open offer to b. S_UNTIL below 0 = b is offline and the offer's clock
# stands still, with -1 - S_UNTIL ticks left (_rest_offers).
enum { S_KIND, S_END, S_BY, S_OFFER, S_UNTIL, S_N }

var difficulty: int = Defs.Difficulty.CHILL
var pvp_setting := PVP_DEFAULT             # the host's lobby choice (saved even while Peaceful forces it off)
var armed_at := 0                          # PvP damage allowed from this tick (OFF->ON notice)
var ever_war := false                      # PvP was effective with 2+ colonies at some point (war possible)
var pvp_seen := false                      # a PvP event was recorded (hit, theft, defeat, elimination): hash gate
var cols := PackedInt64Array()
var pairs := PackedInt64Array()
var _n_on := 0
var _restarts := PackedInt32Array()
var pacts := PackedInt64Array()            # [] = no pact and no offer anywhere (the state of every world without them)
var _pact_bits := 0                        # derived from pacts: 2 bits per pair, the pact part of matrix_key
var _pact_due := NEVER                     # derived from pacts: the next tick an offer or a notice runs out
## SPACE: a pact is between two players, not between two towns, and home alone keeps the table. A planet's relations hold
## home's Sim here (null on home itself) and ask it: nothing to carry over, to save or to hash there.
var lead = null
var told := 0                              # (a planet: home's pact bits its army's tables were last made for, universe.gd _lead)
var towns_away := 0                        # home: bit pid = he has a town on another planet, awake or asleep (derived, universe.gd)
var men_away := 0                          # home: bit pid = soldiers of his came down from orbit there, or somebody's against him (derived)
var came_away := 0                         # home: the `came` of the planets awake, together: who may deal (derived)
var foes_away := 0                         # home: like `came`, who would fight whom on the planets awake now (derived)
var away_off := 0                          # home: bit pid = one of these is out of the game and has no town at home (derived)
var made: Array = []                       # home: [a, b] of the pacts made since the planets last heard of it (universe.gd _settle)
var bdmg := {}                             # H6b: (pid << BLD_SHIFT) | building id -> damage taken; standing buildings only
var came := 0                              # orbit-3: bit a * PLAYERS + b = soldiers of a came down from orbit against b

func _init() -> void:
	cols.resize(PLAYERS * K_N)
	for p in PLAYERS:
		_k_clear(p)
	pairs.resize(PAIRS * P_N)
	for i in PAIRS:
		_p_clear(i)

func setup(diff: int, on: bool) -> void:
	difficulty = diff
	pvp_setting = on
	armed_at = 0

func _k_clear(p: int) -> void:
	var o := p * K_N
	for f in K_N:
		cols[o + f] = 0
	cols[o + K_ONLINE] = 1
	cols[o + K_OFF_SINCE] = -NEVER
	cols[o + K_BACK_UNTIL] = -NEVER
	cols[o + K_KILLER] = -1

func _p_clear(i: int) -> void:
	var o := i * P_N
	pairs[o + P_LAST_HIT] = -NEVER
	pairs[o + P_AS_LAST] = -NEVER
	pairs[o + P_AS_BASE] = 0
	pairs[o + P_AS_TAKEN] = 0

static func _ok(p: int) -> bool:
	return p >= 0 and p < PLAYERS

# --- Setting, difficulty, colonies, presence (all tick-stamped commands) ---------------------------------------

## PvP effective = the host's setting and not Peaceful (Peaceful forces it off).
func pvp_on() -> bool:
	return pvp_setting and difficulty != Defs.Difficulty.PEACEFUL

## Host toggle (WORLD scope). by = the sender: -1 (host SYS) or 0 (the host's pid) only. OFF->ON (effective)
## re-arms the notice. Returns "" or the refusal.
func set_pvp(on: bool, by: int, t: int) -> String:
	if by > 0:
		return "only the host can change PvP"
	var was := pvp_on()
	pvp_setting = on
	_after_switch(was, t)
	return ""

## Host difficulty change (sim.gd "difficulty"): Peaceful forces PvP off; leaving Peaceful re-arms the notice.
func set_difficulty(diff: int, t: int) -> void:
	var was := pvp_on()
	difficulty = diff
	_after_switch(was, t)

func _after_switch(was: bool, t: int) -> void:
	var now_on := pvp_on()
	if now_on and not was:
		armed_at = t + NOTICE_TICKS
	_note_war()

func _note_war() -> void:
	if not ever_war and active() and pvp_on():
		ever_war = true

## A colony is founded (join, or a restart after elimination): fresh slot, 2-day protection from t.
func colony_founded(pid: int, t: int) -> void:
	if not _ok(pid):
		return
	var o := pid * K_N
	var dn: int = cols[o + K_DEFEATS]
	var online: int = cols[o + K_ONLINE]
	var off: int = cols[o + K_OFF_SINCE]
	var back: int = cols[o + K_BACK_UNTIL]
	if cols[o + K_ON] == 0:
		_n_on += 1
	_k_clear(pid)
	cols[o + K_ON] = 1
	cols[o + K_FOUNDED] = t
	cols[o + K_PROT_UNTIL] = t + PROTECTION_TICKS
	cols[o + K_DEFEATS] = dn                     # presence survives a restart; so does the defeat count
	cols[o + K_ONLINE] = online
	cols[o + K_OFF_SINCE] = off
	cols[o + K_BACK_UNTIL] = back
	for q in PLAYERS:                            # old grudges and assaults die with the old colony
		_p_clear(pid * PLAYERS + q)
		_p_clear(q * PLAYERS + pid)
	clear_bld_colony(pid)                        # (and the old colony's building damage)
	if not _elsewhere(pid):
		clear_pacts(pid)                         # (a new colony never inherits a pact or an offer)
	_note_war()

## Load / join-snapshot rebuild (H13): register pid founded at `founded_tick` unless the save already has it.
## Exact for a state that was not saved (fewer than two colonies, so protection never ended early).
func ensure_colony(pid: int, founded_tick: int) -> void:
	if _ok(pid) and cols[pid * K_N + K_ON] == 0:
		colony_founded(pid, founded_tick)

## The colony slot is gone (player removed by the host for good).
func remove_colony(pid: int) -> void:
	if not _ok(pid) or cols[pid * K_N + K_ON] == 0:
		return
	var o := pid * K_N
	var online: int = cols[o + K_ONLINE]
	var off: int = cols[o + K_OFF_SINCE]
	_k_clear(pid)
	clear_bld_colony(pid)
	_n_on -= 1
	if came_any(pid):                            # who came down against his town is still here: his clocks go on
		cols[o + K_ONLINE] = online
		cols[o + K_OFF_SINCE] = off
	if not _elsewhere(pid):
		clear_pacts(pid)

## Presence (host-stamped SYS command, H8). Offline: shielded from off + grace. Back online after the shield had
## started: still shielded for the return window. A reconnect inside the grace leaves no shield.
func set_presence(pid: int, online: bool, t: int) -> void:
	if not _ok(pid):
		return
	_rest_offers(pid, online, t)
	var o := pid * K_N
	if online:
		if cols[o + K_ONLINE] == 0:
			if t >= cols[o + K_OFF_SINCE] + OFFLINE_GRACE_TICKS:
				cols[o + K_BACK_UNTIL] = t + RETURN_WINDOW_TICKS
			elif cols[o + K_BACK_UNTIL] >= cols[o + K_OFF_SINCE] + OFFLINE_GRACE_TICKS:
				cols[o + K_BACK_UNTIL] -= OFFLINE_GRACE_TICKS   # past_grace: that shield was no five minutes away
			cols[o + K_ONLINE] = 1
	elif cols[o + K_ONLINE] == 1:
		cols[o + K_ONLINE] = 0
		cols[o + K_OFF_SINCE] = t

## The world stood still while pid was away: his shield is up now (raids.gd past_grace, Sim._rest_away). K_OFF_SINCE
## stays: back within the five minutes he gets no return window, only what was left of an older one. The mark is a
## K_BACK_UNTIL the five minutes on; a real window never ends that late after he left.
func past_grace(pid: int, t: int) -> void:
	if just_left(pid, t) and not _rests(pid, t):
		var o := pid * K_N
		cols[o + K_BACK_UNTIL] = maxi(cols[o + K_BACK_UNTIL], cols[o + K_OFF_SINCE]) + OFFLINE_GRACE_TICKS

## Is pid in the game, as this world was last told (set_presence)? Not whether his hero stands here.
func is_on(pid: int) -> bool:
	return _ok(pid) and cols[pid * K_N + K_ONLINE] != 0

## Offline for less than the five minutes, by the world's own clock.
func just_left(pid: int, t: int) -> bool:
	return _ok(pid) and cols[pid * K_N + K_ONLINE] == 0 and t < cols[pid * K_N + K_OFF_SINCE] + OFFLINE_GRACE_TICKS

## pid is offline: is his shield up (after the five minutes, or by past_grace)?
func _rests(pid: int, t: int) -> bool:
	return maxi(t, cols[pid * K_N + K_BACK_UNTIL]) >= cols[pid * K_N + K_OFF_SINCE] + OFFLINE_GRACE_TICKS

## SPACE: a town founded at t for a player who is out of the game: sheltered at once, as if he had left long ago.
func shelter(pid: int, t: int) -> void:
	if _ok(pid):
		cols[pid * K_N + K_ONLINE] = 0
		cols[pid * K_N + K_OFF_SINCE] = t - OFFLINE_GRACE_TICKS

# --- Down from orbit (orbit-3) ----------------------------------------------------------------------------------
# A player's soldiers can stand on a planet where he has no town. `came` says who came down against whom, and only that
# pair fights: a third town is never drawn in. When either of the two is out of the game they are at peace from that
# very tick, without the five minutes a neighbour gets.
# An attack from orbit that runs counts as soldiers down, or its shells would hurt nobody. So `came` has two users and ends
# with the last of the men (drops.gd tidy) or with that attack (space/orbit.gd _ground), whichever is later. A pact, the PvP
# switch or the end of the town they came for only stop the fighting (at_odds), and it goes on when that is over.

static func _came_bit(a: int, b: int) -> int:
	return 1 << (a * PLAYERS + b)

## A player who has a town on this planet does not come through here: his soldiers join that town's army (drops.gd land),
## and he fights by the ordinary rules, with the ordinary five minutes after he leaves the game. On purpose: his town is
## there to be fought over all the same.
## Soldiers of a came down against b. here = a is in the game (his slot has kept no clock without a town).
func came_down(a: int, b: int, here: bool, t: int) -> void:
	if a == b or not _ok(a) or not _ok(b):
		return
	if cols[a * K_N + K_ON] == 0 and not keeps_clock(a):
		_k_clear(a)
		if not here:
			shelter(a, t)
	came |= _came_bit(a, b)
	_note_war()

## The last soldier of a who came down against b is dead or gone, and no ship of his attacks b from orbit.
func came_gone(a: int, b: int) -> void:
	if came != 0 and _ok(a) and _ok(b):
		came &= ~_came_bit(a, b)
		_came_tidy()

## Only this way round: is a down against b?
func came_on(a: int, b: int) -> bool:
	return came != 0 and _ok(a) and _ok(b) and (came & _came_bit(a, b)) != 0

func came_pair(a: int, b: int) -> bool:
	return came != 0 and _ok(a) and _ok(b) and (came & (_came_bit(a, b) | _came_bit(b, a))) != 0

## Whether player a is one of any such pair.
func came_any(a: int) -> bool:
	if came == 0 or not _ok(a):
		return false
	for q in PLAYERS:
		if (came & (_came_bit(a, q) | _came_bit(q, a))) != 0:
			return true
	return false

## Whether somebody who is down against player p, or against whom p's men are down, has no pact with him.
func _came_foe(p: int) -> bool:
	for q in PLAYERS:
		if came_pair(p, q) and pact_of(p, q) == 0:
			return true
	return false

## A slot without a town keeps its clocks only while its player's soldiers are down, or while a pact or an offer of his
## stands: an offer made to somebody who is out of the game waits until set_presence says that he is back.
## (On another planet than home `pacts` is empty, and only the soldiers count there: no treaty is made on it, so nothing
## would call _came_tidy when one ends.)
func _came_tidy() -> void:
	for p in PLAYERS:
		if cols[p * K_N + K_ON] == 0 and not keeps_clock(p):
			_k_clear(p)

func keeps_clock(p: int) -> bool:
	if came_any(p):
		return true
	if pacts.is_empty() or not _ok(p):
		return false
	for q in PLAYERS:
		if pact_of(p, q) != 0 or offer_of(p, q) != 0 or offer_of(q, p) != 0:
			return true
	return false

## What of `came` the army's tables follow and matrix_key has no room for: the pairs, who is out of the game, whom a
## shield covers. 0 = no such war at t. 48 bits.
func came_key(t: int) -> int:
	if came == 0 or not war(t):
		return 0
	var k := came
	for p in PLAYERS:
		k |= ((1 if cols[p * K_N + K_ONLINE] == 0 else 0) | (64 if shielded(p, t) else 0)) << (PAIRS + p)
	return k

# --- Queries (O(1), no allocation) ------------------------------------------------------------------------------

func active() -> bool:
	return _n_on >= 2 or came != 0 or not pacts.is_empty()   # (a pact with a player who has no town here: orbit-3)

## PvP damage is possible somewhere at tick t (effective, notice over, two colonies or soldiers from orbit).
func war(t: int) -> bool:
	return (_n_on >= 2 or came != 0) and pvp_setting and difficulty != Defs.Difficulty.PEACEFUL and t >= armed_at

func notice_left(t: int) -> int:
	return maxi(0, armed_at - t) if pvp_on() else 0

func live(pid: int) -> bool:
	return _ok(pid) and cols[pid * K_N + K_ON] == 1 and cols[pid * K_N + K_ELIM] == 0

func protected(pid: int, t: int) -> bool:
	return _ok(pid) and t < cols[pid * K_N + K_PROT_UNTIL]

func protected_left(pid: int, t: int) -> int:
	return maxi(0, int(cols[pid * K_N + K_PROT_UNTIL]) - t) if _ok(pid) else 0

## Offline shield: no PvP damage, no theft, in either direction.
func shielded(pid: int, t: int) -> bool:
	if not _ok(pid):
		return false
	var o := pid * K_N
	if t < cols[o + K_BACK_UNTIL]:
		return true
	return cols[o + K_ONLINE] == 0 and t >= cols[o + K_OFF_SINCE] + OFFLINE_GRACE_TICKS

## 0 none, 1 grace (offline, shield not up yet), 2 shielded offline, 3 return window.
func shield_state(pid: int, t: int) -> int:
	if not _ok(pid):
		return 0
	var o := pid * K_N
	if cols[o + K_ONLINE] == 0:
		return 2 if _rests(pid, t) else 1
	return 3 if t < cols[o + K_BACK_UNTIL] else 0

## The tick the shield of an offline pid went (or goes) up; by past_grace: the tick he left.
func away_from(pid: int) -> int:
	var off: int = cols[pid * K_N + K_OFF_SINCE]
	return off if cols[pid * K_N + K_BACK_UNTIL] >= off + OFFLINE_GRACE_TICKS else off + OFFLINE_GRACE_TICKS

## walls.gd `shield_mask` at tick t (H6): bit p set = pid p's walls take no PvP damage (no war at t: every slot;
## else protected or shielded). Pure, O(PLAYERS), no allocation; changes only when matrix_key(t) does.
func shield_mask(t: int) -> int:
	if not war(t):
		return (1 << PLAYERS) - 1
	var m := 0
	for p in PLAYERS:
		if protected(p, t) or shielded(p, t) or (came != 0 and cols[p * K_N + K_ONLINE] == 0 and _came_foe(p)):
			m |= 1 << p
	return m

## Faction hostility for targeting (H3): non-player pairs keep AD.hostile; two players are hostile while
## pair_war(). Pure; the wiring caches a table keyed by matrix_key(t).
func hostile(fa: int, fb: int, t: int) -> bool:
	var a := AD.faction_pid(fa)
	var b := AD.faction_pid(fb)
	if a < 0 or b < 0:
		return AD.hostile(fa, fb)
	return pair_war(a, b, t)

## Players a and b fight at t: at odds and neither shielded. (Protection is one-way and is checked at damage time: a
## protected colony's soldiers may still fight, which ends its protection.)
func pair_war(a: int, b: int, t: int) -> bool:
	if not at_odds(a, b, t) or shielded(a, t) or shielded(b, t):
		return false
	return not came_pair(a, b) or (cols[a * K_N + K_ONLINE] == 1 and cols[b * K_N + K_ONLINE] == 1)

## Is there a war between a and b at t, whether or not a shield holds it back at this moment: war on, no pact, different
## live colonies; or soldiers of one came down from orbit against the other's live colony.
func at_odds(a: int, b: int, t: int) -> bool:
	if a == b or not war(t):
		return false
	if pact_bits() != 0 and pact_of(a, b) != 0:
		return false
	return feud(a, b, t)

## at_odds but for a pact: would they fight at t without one?
func feud(a: int, b: int, t: int) -> bool:
	if a == b or not war(t):
		return false
	if came == 0 or (live(a) and live(b)):
		return live(a) and live(b)
	return (live(b) and _ok(a) and (came & _came_bit(a, b)) != 0) or (live(a) and _ok(b) and (came & _came_bit(b, a)) != 0)

## Can player a's units damage player b's units/buildings at tick t? Pure: no state change. Use pvp_hit() at
## damage application (it also ends a's protection).
func can_damage(a: int, b: int, t: int) -> bool:
	return pair_war(a, b, t) and not protected(b, t)

func can_rob(a: int, b: int, t: int) -> bool:
	return can_damage(a, b, t)

## Asymmetric targeting row for auto-acquisition (H3): a's units pick b's units only when the hit would land.
## Faction ids in, like hostile().
func may_target(fa: int, fb: int, t: int) -> bool:
	var a := AD.faction_pid(fa)
	var b := AD.faction_pid(fb)
	if a < 0 or b < 0:
		return AD.hostile(fa, fb)
	return can_damage(a, b, t)

## True when a hitting b at t is retaliation (b tried to hit a within RETALIATE_TICKS).
func retaliating(a: int, b: int, t: int) -> bool:
	if not _ok(a) or not _ok(b):
		return false
	return t - pairs[(b * PLAYERS + a) * P_N + P_LAST_HIT] <= RETALIATE_TICKS

## Changes only on a toggle, difficulty, notice end, found/remove/eliminate, a shield/protection edge or a pact edge
## (accepted, notice served; 30 more bits, so a pact keeps the word non-zero with PvP off too: ally gates): the
## wiring rebuilds its HOS table when this differs from the last value. One word, O(PLAYERS), no allocation.
func matrix_key(t: int) -> int:
	var bits := pact_bits()
	if not war(t):
		return 0 if bits == 0 else (1 << 30) | bits
	var k := 1
	for p in PLAYERS:
		k = (k << 2) | (1 if live(p) and not shielded(p, t) else 0) | (2 if protected(p, t) else 0)
	return k if bits == 0 else (k << 30) | bits

# --- Pacts ----------------------------------------------------------------------------------------------------

static func _sr(a: int, b: int) -> int:
	return (mini(a, b) * PLAYERS + maxi(a, b)) * S_N

## A planet away from home: from now on the pacts are the ones in home's table, on home's clock (`t` is not used then).
func follow(home_sim) -> void:
	lead = home_sim
	told = 0
	pacts = PackedInt64Array()
	_pact_derive()

func _book() -> PackedInt64Array:
	return pacts if lead == null else lead.relations.pacts

func _clock(t: int) -> int:
	return t if lead == null else lead.tick

func pact_bits() -> int:
	return _pact_bits if lead == null else lead.relations._pact_bits

## Does any pact stand or any offer wait?
func has_pacts() -> bool:
	return not _book().is_empty()

## Has pid a town on another planet than home, or soldiers from orbit down there (or somebody's down against him)?
func _elsewhere(pid: int) -> bool:
	return _ok(pid) and ((towns_away | men_away) >> pid) & 1 == 1

## The players in a word of pairs like `came`, as bits.
static func came_pids(word: int) -> int:
	var m := 0
	if word != 0:
		for a in PLAYERS:
			for b in PLAYERS:
				if word & _came_bit(a, b) != 0:
					m |= 1 << a | 1 << b
	return m

## Is a town of his, on whatever planet, in the game?
func has_town(pid: int) -> bool:
	if lead != null:
		return lead.relations.has_town(pid)
	return live(pid) or (_ok(pid) and (towns_away >> pid) & 1 == 1)

## Is pid in the game, for the clock of an offer made to him?
func _hears(pid: int) -> bool:
	return cols[pid * K_N + K_ONLINE] != 0 if live(pid) or not _elsewhere(pid) else (away_off >> pid) & 1 == 0

## 0 none, 1 peace, 2 ally. A broken pact still counts until its notice is served.
func pact_of(a: int, b: int) -> int:
	var bk := _book()
	if bk.is_empty() or a == b or not _ok(a) or not _ok(b):
		return 0
	return bk[_sr(a, b) + S_KIND]

## Ticks until a broken pact ends (0 = no notice running).
func pact_left(a: int, b: int, t: int) -> int:
	if pact_of(a, b) == 0:
		return 0
	var e: int = _book()[_sr(a, b) + S_END]
	return maxi(0, e - _clock(t)) if e > 0 else 0

## Who broke the pact now on notice (-1 = nobody).
func pact_breaker(a: int, b: int) -> int:
	if pact_of(a, b) == 0 or _book()[_sr(a, b) + S_END] == 0:
		return -1
	return _book()[_sr(a, b) + S_BY]

## The kind of from's open offer to `to` (0 = none).
func offer_of(from: int, to: int) -> int:
	var bk := _book()
	if bk.is_empty() or from == to or not _ok(from) or not _ok(to):
		return 0
	return bk[(from * PLAYERS + to) * S_N + S_OFFER]

func offer_left(from: int, to: int, t: int) -> int:
	if offer_of(from, to) == 0:
		return 0
	var u: int = _book()[(from * PLAYERS + to) * S_N + S_UNTIL]
	return maxi(0, u - _clock(t)) if u >= 0 else -1 - u

## from's offer to `to` waits until `to` is back.
func offer_rests(from: int, to: int) -> bool:
	return offer_of(from, to) != 0 and _book()[(from * PLAYERS + to) * S_N + S_UNTIL] < 0

## Player pid comes or goes: the clocks of the offers made to him go on or stand still.
func _rest_offers(pid: int, online: bool, t: int) -> void:
	if pacts.is_empty():
		return
	for a in PLAYERS:
		if offer_of(a, pid) != 0 and offer_rests(a, pid) == online:
			var o := (a * PLAYERS + pid) * S_N + S_UNTIL
			pacts[o] = t - 1 - pacts[o]                     # until <-> -1 - ticks left: the same sum both ways
	_pact_derive()

## The host banned pid: the offers made to him and by him end, and the other side hears it.
func banned(sim, pid: int) -> void:
	if pacts.is_empty() or not _ok(pid):
		return
	for a in PLAYERS:
		var k := offer_of(a, pid)
		if k != 0:
			_offer_set(a, pid, 0, 0)
			sim.event("Your offer of %s to %s ended: that player is banned." % [_offer_word(k), _pname(sim, pid)], a)
		k = offer_of(pid, a)
		if k != 0:
			_offer_set(pid, a, 0, 0)
			sim.event("The offer of %s from %s ended: that player is banned." % [_offer_word(k), _pname(sim, pid)], a)
	_pact_derive()

## After a load, as Deals.load_rest: a world from before v0.3.1 kept these clocks running for who was offline.
func load_rest(t: int) -> void:
	for pid in PLAYERS:
		if cols[pid * K_N + K_ONLINE] == 0 and _ok(pid): _rest_offers(pid, false, t)

## The "pact" command, `from` = the sender the session stamped. Returns {"err": why} and changes nothing, or
## {"did": "offer" | "accept" | "decline" | "withdraw" | "break", "kind": 1 | 2}.
## withdraw only ever takes back the sender's own open offer; break only ever gives notice on a pact that stands.
func pact(from: int, to: int, op: String, kind: int, t: int) -> Dictionary:
	if lead != null:
		return {"err": "pacts are made at home"}   # (universe.gd HOME_ONLY: no order comes this way)
	if not _ok(from) or not _ok(to) or from == to or not may_deal(from, to):
		return {"err": "no such player"}
	if kind != PACT_PEACE and kind != PACT_ALLY:
		return {"err": "unknown pact"}
	var now_k := pact_of(from, to)
	var ending: bool = pact_left(from, to, t) > 0
	match op:
		"offer":
			if not pvp_on():
				return {"err": "PvP is off"}
			if now_k >= kind and not ending:
				return {"err": "you are already allies" if now_k == PACT_ALLY else "you are already at peace"}
			if offer_of(to, from) == kind:
				return _pact_make(from, to, kind)
			if offer_of(from, to) == kind:
				return {"err": "you already offered that"}
			if pacts.is_empty():
				pacts.resize(PAIRS * S_N)
				pacts.fill(0)
			_offer_set(from, to, kind, t + PACT_OFFER_TICKS if _hears(to) else -1 - PACT_OFFER_TICKS)
			_pact_derive()
			return {"did": "offer", "kind": kind}
		"accept":
			if not pvp_on():
				return {"err": "PvP is off"}
			if offer_of(to, from) != kind:
				return {"err": "there is no such offer"}
			return _pact_make(from, to, kind)
		"decline":
			if offer_of(to, from) != kind:
				return {"err": "there is no such offer"}
			_offer_set(to, from, 0, 0)
			_pact_derive()
			return {"did": "decline", "kind": kind}
		"withdraw":
			if offer_of(from, to) != kind:
				return {"err": "there is no open offer to take back"}
			_offer_set(from, to, 0, 0)
			_pact_derive()
			return {"did": "withdraw", "kind": kind}
		"break":
			if now_k != kind:
				return {"err": "there is no such pact"}
			if ending:
				return {"err": "it is already ending"}
			_offer_set(from, to, 0, 0)
			var o := _sr(from, to)
			pacts[o + S_END] = t + PACT_NOTICE_TICKS
			pacts[o + S_BY] = from
			_pact_derive()
			return {"did": "break", "kind": kind}
	return {"err": "unknown pact order"}

## May a and b make a pact? Two towns, wherever they are; or soldiers of one came down from orbit against the other, on
## whatever planet; or something stands between them already. (Home's table decides for every planet, as with the pacts.)
func may_deal(a: int, b: int) -> bool:
	if lead != null:
		return lead.relations.may_deal(a, b)
	if (has_town(a) and has_town(b)) or men_between(a, b):
		return true
	return pact_of(a, b) != 0 or offer_of(a, b) != 0 or offer_of(b, a) != 0

## Did soldiers of one of them come down from orbit against the other, on whatever planet that is awake?
func men_between(a: int, b: int) -> bool:
	if lead != null:
		return lead.relations.men_between(a, b)
	return came_pair(a, b) or (came_away != 0 and _ok(a) and _ok(b) and came_away & (_came_bit(a, b) | _came_bit(b, a)) != 0)

## Who would fight whom on this planet at t, as a word like `came` (the lower number first): no pact and no shield here.
func foes(t: int) -> int:
	var m := 0
	for a in PLAYERS:
		if not protected(a, t):
			for b in range(a + 1, PLAYERS):
				if not protected(b, t) and pair_war(a, b, t):
					m |= _came_bit(a, b)
	return m

## Home: these two would fight now on another planet, so there is a fight for a peace to end, whatever shields them at home.
func foes_afar(a: int, b: int) -> bool:
	return foes_away != 0 and _ok(a) and _ok(b) and foes_away & _came_bit(mini(a, b), maxi(a, b)) != 0

func _offer_set(from: int, to: int, kind: int, until: int) -> void:
	var o := (from * PLAYERS + to) * S_N
	pacts[o + S_OFFER] = kind
	pacts[o + S_UNTIL] = until

func _pact_make(a: int, b: int, kind: int) -> Dictionary:
	_offer_set(a, b, 0, 0)
	_offer_set(b, a, 0, 0)
	var o := _sr(a, b)
	pacts[o + S_KIND] = kind
	pacts[o + S_END] = 0
	pacts[o + S_BY] = 0
	_pact_derive()
	return {"did": "accept", "kind": kind}

## Offers and notices that run out at t (one int compare on every other tick). Returns [what, a, b, kind, ...] in
## ascending row order: what 1 = a's offer to b ran out, 2 = the pact of a and b is over.
func pact_tick(t: int) -> PackedInt32Array:
	var out := PackedInt32Array()
	if t < _pact_due:
		return out
	for a in PLAYERS:
		for b in PLAYERS:
			var o := (a * PLAYERS + b) * S_N
			if pacts[o + S_OFFER] != 0 and pacts[o + S_UNTIL] >= 0 and t >= pacts[o + S_UNTIL]:
				if not _hears(b):                              # (a world from before v0.3.1: he was already away)
					pacts[o + S_UNTIL] = -1 - PACT_OFFER_TICKS
				else:
					out.append_array(PackedInt32Array([1, a, b, int(pacts[o + S_OFFER])]))
					_offer_set(a, b, 0, 0)
			if pacts[o + S_END] > 0 and t >= pacts[o + S_END]:
				out.append_array(PackedInt32Array([2, a, b, int(pacts[o + S_KIND])]))
				pacts[o + S_KIND] = 0
				pacts[o + S_END] = 0
				pacts[o + S_BY] = 0
	_pact_derive()
	return out

# --- Pacts in the sim (sim.gd calls these; the messages and the refusals live here, not in sim.gd) ----------------

static func _pname(sim, pid: int) -> String:
	var nm := String(sim.players[pid].name) if pid >= 0 and pid < sim.players.size() else ""
	return nm if nm != "" else "Player %d" % (pid + 1)

static func _offer_word(kind: int) -> String:
	return "an alliance" if kind == PACT_ALLY else "peace"

## The "pact" command from player `who`: apply it and tell both sides (accept and break: everyone).
func pact_cmd(sim, who: int, cmd: Dictionary) -> void:
	var to := int(cmd.get("to", -1))
	var r := pact(who, to, str(cmd.get("op", "")), PACT_KINDS.find(str(cmd.get("kind", ""))), sim.tick)
	if r.has("err"):
		sim.event("Can't do that: %s." % r.err, who)
		return
	var me := _pname(sim, who)
	var you := _pname(sim, to)
	var w := _offer_word(int(r.kind))
	match String(r.did):
		"offer":
			sim.event("You offered %s %s." % [you, w], who)
			sim.event("%s offers you %s. Answer within a day (L)." % [me, w], to)
		"withdraw":
			sim.event("You took back your offer of %s to %s." % [w, you], who)
			sim.event("%s took back the offer of %s." % [me, w], to)
		"decline":
			sim.event("You turned down %s with %s." % [w, you], who)
			sim.event("%s turned down your offer of %s." % [me, w], to)
		"accept":
			_stand_down(sim, who, to)
			_stand_down(sim, to, who)
			if not made.has([who, to]):
				made.append([who, to])
			sim.event(("%s and %s are now allies." if int(r.kind) == PACT_ALLY else "%s and %s made peace.") % [me, you])
		"break":
			sim.event("%s broke the %s with %s. It ends in 1 day." % [me, "alliance" if int(r.kind) == PACT_ALLY else "peace", you])

## Offers and notices that end at this tick (sim.gd _step_multi, just before _rel_sync).
func pact_step(sim) -> void:
	var ev := pact_tick(sim.tick)
	for i in range(0, ev.size(), 4):
		var a := _pname(sim, ev[i + 1])
		var b := _pname(sim, ev[i + 2])
		if ev[i] == 1:
			sim.event("Your offer of %s to %s ran out." % [_offer_word(ev[i + 3]), b], ev[i + 1])
			sim.event("The offer of %s from %s ran out." % [_offer_word(ev[i + 3]), a], ev[i + 2])
		else:
			sim.event("The %s between %s and %s is over." % ["alliance" if ev[i + 3] == PACT_ALLY else "peace", a, b])

## Why player `who` may not give this army order ("" = no pact in the way). Reads only: the UI asks it too, before
## it sends. attack = the target unit's owner; engage, fire_area and an air strike = whose building or wall stands
## on the tile. Every other order passes.
func pact_refusal(sim, who: int, cmd: Dictionary) -> String:
	if pact_bits() == 0:
		return ""
	var ty := String(cmd.get("type", ""))
	var op := String(cmd.get("op", ""))
	var foe := -1
	if ty == "army_order" and op == "attack":
		foe = _unit_pid(sim.army, int(cmd.get("target", -1)))
	elif (ty == "army_order" and (op == "engage" or op == "fire_area")) or (ty == "air_order" and op == "strike"):
		foe = _partner_at(sim, who, int(cmd.get("x", -1)), int(cmd.get("y", -1)))
		if foe < 0 and int(cmd.get("x2", -1)) >= 0:
			foe = _partner_at(sim, who, int(cmd.get("x2", -1)), int(cmd.get("y2", -1)))
	var k := pact_of(who, foe)
	if k == PACT_NONE:
		return ""
	var nm := _pname(sim, foe)
	if pact_left(who, foe, sim.tick) > 0:
		return "Your %s with %s has not ended yet." % ["alliance" if k == PACT_ALLY else "peace", nm]
	return ("You are allied with %s. Break it first." if k == PACT_ALLY else "You have a peace with %s. Break it first.") % nm

static func _unit_pid(army, u: int) -> int:
	return AD.faction_pid(army.faction[u]) if u >= 0 and u < army.n and army.is_live(u) else -1

## The pact partner of `who` whose building or wall piece covers tile (tx, ty), -1 none.
func _partner_at(sim, who: int, tx: int, ty: int) -> int:
	if tx < 0 or ty < 0:
		return -1
	var at := Vector2i(posmod(tx, Defs.WORLD_W), ty)
	for p in sim.players:
		if p.colony == null or pact_of(who, p.pid) == PACT_NONE:
			continue
		if p.colony.walls != null and p.colony.walls.kind_at(at.x, at.y) >= 0:
			return p.pid
		for b in p.colony.buildings:
			if p.colony.dist_to_building(at, b) == 0:
				return p.pid
	return -1

## A pact was just made: squads of a that were told to attack b's soldiers, or to shell b's buildings, stop.
func _stand_down(sim, a: int, b: int) -> void:
	var S = sim.army.squads
	var O = sim.army.orders
	for sq in S.n:
		if S.alive[sq] == 0 or AD.faction_pid(S.faction[sq]) != a:
			continue
		var hit: bool = S.op[sq] == AD.Op.ATTACK and _unit_pid(sim.army, S.otarget[sq]) == b
		if S.op[sq] == AD.Op.FIRE_AREA:
			hit = _partner_at(sim, a, S.ox[sq] / AD.SUB, S.oy[sq] / AD.SUB) == b
		for i in (O.queue_len(sq) if O != null else 0):
			var r: int = O._rec(sq, i)
			hit = hit or (O.q[r + O.F_KIND] == O.Kind.ATTACK and _unit_pid(sim.army, O.q[r + O.F_TGT]) == b)
		if hit:
			sim.army.apply_command({"type": "army_order", "tick": sim.tick, "squads": [sq], "op": "stop", "x": -1, "y": -1})

## Every pact and offer of pid is gone (founded afresh, removed, eliminated).
func clear_pacts(pid: int) -> void:
	if pacts.is_empty():
		return
	for q in PLAYERS:
		for f in S_N:
			pacts[(pid * PLAYERS + q) * S_N + f] = 0
			pacts[(q * PLAYERS + pid) * S_N + f] = 0
	_pact_derive()

## The derived words after any change; back to [] when nothing stands (save and hash as if there never was one).
func _pact_derive(tidy := true) -> void:
	_pact_bits = 0
	_pact_due = NEVER
	var used := false
	if pacts.is_empty():
		return
	for a in PLAYERS:
		for b in PLAYERS:
			var o := (a * PLAYERS + b) * S_N
			if pacts[o + S_OFFER] != 0:
				used = true
				if pacts[o + S_UNTIL] >= 0:
					_pact_due = mini(_pact_due, pacts[o + S_UNTIL])
			if a < b:
				_pact_bits = (_pact_bits << 2) | int(pacts[o + S_KIND])
				if pacts[o + S_KIND] != 0:
					used = true
					if pacts[o + S_END] > 0:
						_pact_due = mini(_pact_due, pacts[o + S_END])
	if not used:
		pacts = PackedInt64Array()
	if tidy:
		_came_tidy()                             # (whose last agreement ended, and he has no town here)

## Bit f set = faction f is a player whose pact with pid is `kind` (walls.gd friend_mask / shut_mask).
func pact_mask(pid: int, kind: int) -> int:
	var m := 0
	if pact_bits() != 0:
		for q in PLAYERS:
			if pact_of(pid, q) == kind:
				m |= 1 << AD.player_faction(q)
	return m

## A save from when every planet kept a table of its own: one planet's rows (_pact_flat), its clock at `there`, home's at
## `now`. A pact on any planet counts and the strongest wins: one that nobody broke, then an alliance, then the later end.
## Offers made there are dropped, and so is one at home for no more than what now stands.
func take_over(rows: Array, there: int, now: int) -> void:
	for i in range(0, rows.size() - S_N, S_N + 1):
		var row := int(rows[i])
		var kind := int(rows[i + 1 + S_KIND])
		var a := row / PLAYERS
		var b := row % PLAYERS
		if kind == PACT_NONE or row < 0 or row >= PAIRS or a >= b:
			continue
		var end := int(rows[i + 1 + S_END])
		end = 0 if end <= 0 else now + maxi(1, end - there)
		var was := pact_of(a, b)
		if was != PACT_NONE:
			var e: int = pacts[_sr(a, b) + S_END]
			if (e == 0) != (end == 0):
				if e == 0:
					continue
			elif kind < was or (kind == was and end <= e):
				continue
		if pacts.is_empty():
			pacts.resize(PAIRS * S_N)
			pacts.fill(0)
		var o := _sr(a, b)
		pacts[o + S_KIND] = kind
		pacts[o + S_END] = end
		pacts[o + S_BY] = int(rows[i + 1 + S_BY]) if end > 0 else 0
		for e: Array in [[a, b], [b, a]]:
			if end == 0 and offer_of(e[0], e[1]) != 0 and offer_of(e[0], e[1]) <= kind:
				_offer_set(e[0], e[1], 0, 0)
	_pact_derive()

## The rows in use, ascending: [row, kind, end, by, offer, until, ...] (save and hash).
func _pact_flat() -> Array:
	var out: Array = []
	for i in pacts.size() / S_N:
		if pacts[i * S_N + S_KIND] != 0 or pacts[i * S_N + S_OFFER] != 0:
			out.append(i)
			for f in S_N:
				out.append(int(pacts[i * S_N + f]))
	return out

# --- Damage-time mutations ------------------------------------------------------------------------------------

## Call at DAMAGE APPLICATION for every hit by player a's unit/turret on player b's unit/building (H4). Records
## the attempt (so b's answer counts as defence), ends a's protection unless a is retaliating, then returns
## whether the hit lands. Returns false and changes nothing when the pair is not at war.
func pvp_hit(a: int, b: int, t: int) -> bool:
	if not pair_war(a, b, t):
		return false
	pvp_seen = true
	pairs[(a * PLAYERS + b) * P_N + P_LAST_HIT] = t
	if t < cols[a * K_N + K_PROT_UNTIL] and not retaliating(a, b, t):
		cols[a * K_N + K_PROT_UNTIL] = t          # protection ends the moment a attacks another player
	return t >= cols[b * K_N + K_PROT_UNTIL]

## Soldiers: a downed soldier of b hit by a is killed only on Hard (Chill: knocked out).
func may_kill(_a: int, _b: int) -> bool:
	return difficulty == Defs.Difficulty.HARD

## Chill immunity floor for PvP building damage: the HQ and, while `others_left` (non-HQ buildings standing,
## this one included) <= CHILL_KEEP, every building take no damage. Returns the damage to apply (0 or dmg).
func building_damage(a: int, b: int, is_hq: bool, others_left: int, dmg: int, t: int) -> int:
	if dmg <= 0 or not pvp_hit(a, b, t):
		return 0
	if difficulty == Defs.Difficulty.CHILL and (is_hq or others_left <= CHILL_KEEP):
		return 0
	return dmg

## Theft (H7): grant up to THEFT_CAP_PCT of the stock b held when this assault began, minus what a already took
## in it. A new assault starts after ASSAULT_GAP_TICKS without theft by a from b. Returns the amount granted.
func rob(a: int, b: int, stock_now: int, want: int, t: int) -> int:
	if want <= 0 or stock_now <= 0 or not can_rob(a, b, t):
		return 0
	pvp_seen = true
	var o := (a * PLAYERS + b) * P_N
	if t - pairs[o + P_AS_LAST] > ASSAULT_GAP_TICKS:
		pairs[o + P_AS_BASE] = stock_now
		pairs[o + P_AS_TAKEN] = 0
	pairs[o + P_AS_LAST] = t
	var cap: int = pairs[o + P_AS_BASE] * int(THEFT_CAP_PCT[clampi(difficulty, 0, 2)]) / 100
	var got := mini(mini(want, stock_now), maxi(0, cap - int(pairs[o + P_AS_TAKEN])))
	if got > 0:
		pairs[o + P_AS_TAKEN] += got
	return got

## Static cap for a whole assault (UI and tests).
func theft_cap(stock: int) -> int:
	return maxi(0, stock) * int(THEFT_CAP_PCT[clampi(difficulty, 0, 2)]) / 100

## A PvP hit destroyed one of b's buildings (H6). others_left_after = non-HQ buildings still standing, hq_left =
## the HQ still stands. Chill: reaching the floor = defeated -> fresh 2-day protection (returns true). Hard: no
## HQ and nothing left = eliminated (restart queued; returns true).
func building_lost(a: int, b: int, _is_hq: bool, hq_left: bool, others_left_after: int, t: int) -> bool:
	if not live(b) or not war(t):                # only a landed PvP hit (war on at t) destroys a building here
		return false
	if difficulty == Defs.Difficulty.CHILL:
		if others_left_after <= CHILL_KEEP and not protected(b, t):
			reprotect(b, t)
			return true
		return false
	return check_eliminated(b, hq_left, others_left_after, a, t)

## H6b building hit points (pure; colony buildings have no "hp" except some army rows).
## `cost`: what a grown building cost at its own level (level-nums); left out = its kind's.
static func building_hp(kind: String, cost: Array = []) -> int:
	var d: Dictionary = Defs.bdef(kind)
	if d.has("hp"):
		return maxi(1, int(d.hp))
	var n := 0
	for v in (d.get("cost", []) if cost.is_empty() else cost):
		n += int(v)
	return maxi(BLD_HP_MIN, n * BLD_HP_PER_COST)

## Damage player pid's building bid has taken in PvP sieges (0 = none or unknown).
func bld_damage(pid: int, bid: int) -> int:
	return int(bdmg.get((pid << BLD_SHIFT) | bid, 0))

## H6b: adds dmg (what building_damage returned, > 0) to the building's damage; returns the new total. The caller
## razes the building at building_hp() and then calls clear_bld() and building_lost().
func add_bld_damage(pid: int, bid: int, dmg: int) -> int:
	var k := (pid << BLD_SHIFT) | bid
	var v: int = int(bdmg.get(k, 0)) + dmg
	bdmg[k] = v
	return v

func clear_bld(pid: int, bid: int) -> void:
	bdmg.erase((pid << BLD_SHIFT) | bid)

## Drops every damage entry of pid (its colony was founded afresh or removed). O(1) while nothing is damaged.
func clear_bld_colony(pid: int) -> void:
	if bdmg.is_empty():
		return
	for k in bdmg.keys():
		if (int(k) >> BLD_SHIFT) == pid:
			bdmg.erase(k)

## [key, damage, key, damage, ...] in ascending key order (save and hash never depend on the Dictionary's order).
func _bld_flat() -> Array:
	var ks: Array = bdmg.keys()
	ks.sort()
	var out: Array = []
	for k in ks:
		out.append(int(k))
		out.append(int(bdmg[k]))
	return out

## Chill defeat: the same 2-day window again from t. Records a PvP event (flips the hash gate).
func reprotect(pid: int, t: int) -> void:
	if not live(pid):
		return
	pvp_seen = true
	var o := pid * K_N
	cols[o + K_PROT_UNTIL] = t + PROTECTION_TICKS
	cols[o + K_DEFEATS] += 1

## Hard: a colony with no HQ and no buildings is eliminated; its player gets a restart request (H11). An
## elimination records a PvP event (flips the hash gate), whatever removed the last building. Only in a PvP world
## (two or more colonies, PvP effective): single-player and PvP-off worlds never eliminate, so never hash.
func check_eliminated(pid: int, hq_left: bool, others_left: int, by: int, t: int) -> bool:
	if difficulty != Defs.Difficulty.HARD or not live(pid) or hq_left or others_left > 0:
		return false
	if _n_on < 2 or not pvp_on():                # no PvP world (single player, PvP off): no elimination
		return false
	pvp_seen = true
	var o := pid * K_N
	cols[o + K_ELIM] = t + 1                     # > 0 = eliminated (tick + 1 so tick 0 still reads as set)
	cols[o + K_KILLER] = by if _ok(by) and by != pid else -1
	cols[o + K_DEFEATS] += 1
	_restarts.append(pid)
	if not _elsewhere(pid):
		clear_pacts(pid)
	return true

func eliminated(pid: int) -> bool:
	return _ok(pid) and cols[pid * K_N + K_ELIM] > 0

func killer(pid: int) -> int:
	return int(cols[pid * K_N + K_KILLER]) if _ok(pid) else -1

func defeats(pid: int) -> int:
	return int(cols[pid * K_N + K_DEFEATS]) if _ok(pid) else 0

static func elim_loot(stock: int) -> int:
	return mini(maxi(0, stock) * ELIM_LOOT_PCT / 100, ELIM_LOOT_MAX)

func restart_count() -> int:
	return _restarts.size()

## Pids waiting for a fresh colony, ascending; clears the queue. Allocates only when called with work (H11).
func take_restarts() -> PackedInt32Array:
	var out := _restarts
	out.sort()
	_restarts = PackedInt32Array()
	return out

# --- Save and hash -------------------------------------------------------------------------------------------

## Hash gate: no PvP event has been recorded yet. Only the recording mutations flip it (pvp_hit incl. through
## building_damage, rob past its gate, reprotect / building_lost on Chill, check_eliminated), on the same tick
## on every peer. "Two colonies with PvP on" alone never hashes, so a multiplayer world where nobody fights
## hashes exactly as before relations existed, at any PvP setting. Pure queries never flip it.
func hashed() -> bool:
	return pvp_seen or not _restarts.is_empty() or not bdmg.is_empty()

## Save gate: nothing worth keeping (single colony or none, setting and notice at their defaults, never at war).
## Multiplayer worlds with PvP off still save their timers, so switching it on later starts from the truth.
func is_empty() -> bool:
	return pacts.is_empty() and not hashed() and not ever_war and not active() and pvp_setting == PVP_DEFAULT and armed_at == 0 \
		and bdmg.is_empty() and not _was_away()

## Somebody is or was offline: a server's only colony too. His shield (raids.gd restore_presence) must survive a load.
func _was_away() -> bool:
	for p in PLAYERS:
		if cols[p * K_N + K_ONLINE] == 0 or cols[p * K_N + K_BACK_UNTIL] != -NEVER:
			return true
	return false

## Save gate (wire-b, gate c): true when a fresh Relations with setup(difficulty, PVP_DEFAULT) and
## ensure_colony(pid, founded) for every live colony behaves exactly like this one from tick t on. Stale presence
## timers (an offline spell long over), a notice already served and ever_war only differ in values no query reads
## after t. Anything a PvP event, a toggle or a live presence timer wrote is kept (saved).
func rebuildable(t: int) -> bool:
	if hashed() or not pacts.is_empty() or pvp_setting != PVP_DEFAULT or armed_at > t or not bdmg.is_empty() \
			or came != 0:
		return false
	for p in PLAYERS:
		var o := p * K_N
		if cols[o + K_ON] == 0:
			continue
		if cols[o + K_ONLINE] == 0 or t < cols[o + K_BACK_UNTIL] or cols[o + K_ELIM] != 0 \
				or cols[o + K_DEFEATS] != 0 or cols[o + K_PROT_UNTIL] != cols[o + K_FOUNDED] + PROTECTION_TICKS:
			return false
	return true

## The sim's save entry: {} while rebuildable(t) (the load rebuilds it from the players' joined ticks), else to_dict().
func save_dict(t: int) -> Dictionary:
	return {} if rebuildable(t) else to_dict()

## Hash words; empty until hashed() or a pact stands, so peace, PvP-off and single-player hashes are unchanged.
## The pact block comes last and alone when nothing else is hashed: the timers before it may still differ between a
## running host and a peer that loaded (rebuildable), so a pact must not pull them in.
func canonical() -> PackedInt32Array:
	var out := _canonical_war()
	if not pacts.is_empty():
		out.append(PACT_MARK)
		for v in _pact_flat():
			out.append(int(v) & 0xffffffff)
			out.append((int(v) >> 32) & 0xffffffff)
	if came != 0:                                # orbit-3: the same rule: its own block, without the old timers
		var away := 0
		for p in PLAYERS:
			if cols[p * K_N + K_ONLINE] == 0 and came_any(p):
				away |= 1 << p
		out.append_array(PackedInt32Array([CAME_MARK, came & 0xffffffff, (came >> 32) & 0xffffffff, away]))
	return out

func _canonical_war() -> PackedInt32Array:
	var out := PackedInt32Array()
	if not hashed():
		return out
	out.append_array(PackedInt32Array([VERSION, difficulty, 1 if pvp_setting else 0, armed_at & 0xffffffff,
		1 if ever_war else 0, 1 if pvp_seen else 0, _n_on, _restarts.size()]))
	for v in cols:
		out.append(v & 0xffffffff)
		out.append((v >> 32) & 0xffffffff)
	for v in pairs:
		out.append(v & 0xffffffff)
		out.append((v >> 32) & 0xffffffff)
	for v in _restarts:
		out.append(v)
	if not bdmg.is_empty():                      # H6b: only while a building is damaged (older hashes unchanged)
		var fl := _bld_flat()
		out.append(bdmg.size())
		for i in range(0, fl.size(), 2):
			out.append(int(fl[i]) & 0xffffffff)
			out.append((int(fl[i]) >> 32) & 0xffffffff)
			out.append(int(fl[i + 1]) & 0xffffffff)
	return out

## Plain ints only (JSON-safe: every value at or under 2^50). {} while is_empty() (absent = fresh state).
func to_dict() -> Dictionary:
	if is_empty():
		return {}
	var d := {"v": VERSION, "diff": difficulty, "pvp": pvp_setting, "armed": armed_at, "war": ever_war,
		"seen": pvp_seen, "cols": Array(cols), "pairs": Array(pairs), "restarts": Array(_restarts)}
	if not bdmg.is_empty():
		d["bdmg"] = _bld_flat()                  # H6b (optional key: absent = no building damaged)
	if not pacts.is_empty():
		d["pacts"] = _pact_flat()                # pacts-a1 (optional key: absent = no pact, no offer)
	if came != 0:
		d["came"] = came                         # orbit-3 (optional key: absent = nobody came down)
	return d

## Accepts a to_dict() result after a JSON round trip (numbers as floats). {} = keep the fresh state; the sim
## then calls ensure_colony() for every existing player (H13), which rebuilds an inactive state exactly.
func from_dict(d: Dictionary) -> void:
	if d.is_empty():
		return
	difficulty = int(d.get("diff", difficulty))
	pvp_setting = bool(d.get("pvp", pvp_setting))
	armed_at = int(d.get("armed", 0))
	ever_war = bool(d.get("war", false))
	pvp_seen = bool(d.get("seen", false))          # absent (older saves) = no PvP event yet
	var kc := _ints(d.get("cols", []))
	if kc.size() == PLAYERS * K_N:
		cols = kc
	var pc := _ints(d.get("pairs", []))
	if pc.size() == PAIRS * P_N:
		pairs = pc
	_restarts = PackedInt32Array()
	for v in d.get("restarts", []):
		_restarts.append(int(v))
	bdmg = {}
	var fl: Array = d.get("bdmg", [])
	for i in range(0, fl.size() - 1, 2):
		bdmg[int(fl[i])] = int(fl[i + 1])
	pacts = PackedInt64Array()
	var pf := _ints(d.get("pacts", []))
	if pf.size() > 0:
		pacts.resize(PAIRS * S_N)
		pacts.fill(0)
		for i in range(0, pf.size() - S_N, S_N + 1):
			if pf[i] >= 0 and pf[i] < PAIRS:
				for f in S_N:
					pacts[pf[i] * S_N + f] = pf[i + 1 + f]
	came = int(d.get("came", 0)) & ((1 << PAIRS) - 1)
	_pact_derive(false)                            # (cols as they were saved: whoever goes on running has them too)
	_n_on = 0
	for p in PLAYERS:
		_n_on += int(cols[p * K_N + K_ON])

static func _ints(a) -> PackedInt64Array:
	var out := PackedInt64Array()
	if not (a is Array):
		return out
	out.resize(a.size())
	for i in a.size():
		out[i] = int(a[i])
	return out
