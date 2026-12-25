extends RefCounted
## What goes on over the planets: warnings, fights, soldiers on their way down and marks. One per Universe (u.orbit), on
## the Universe's own tick. The ships themselves stay in the fleet (ship.gd): one that stands by has phase ORBIT.
## A player who is out of the game is never hurt: with one of the two gone their row stands still (`off`), and everything
## that is in the air against anybody who left is dropped.
## Rows are plain whole numbers in a fixed order, no dice, and no cache may steer a step. Nothing going on = {}.

const Ships = preload("res://sim/space/ship.gd")
const Flights = preload("res://sim/space/flights.gd")
const CmdCheck = preload("res://sim/cmd_check.gd")
const Manifest = preload("res://sim/space/manifest.gd")
const Drops = preload("res://sim/space/drops.gd")
const Defs = preload("res://sim/defs.gd")
const Combat = preload("res://sim/army/combat.gd")
const AD = preload("res://sim/army/army_defs.gd")
const Relations = preload("res://sim/army/relations.gd")

enum Task { STAND, ATTACK, BLOCK, RUN }             # RUN (run through) is an order only, never a ship's standing task

const WARN := 5400                                  # at least 3 minutes from the order to the first shot (30 ticks = 1 second)
const ATTACK_MAX := 18000                           # the longest attack: 10 minutes
const REST := 18000                                 # then nobody may start anything against that player there for 10 minutes
const UP := 300                                     # from his own planet up into orbit
const LEAVE := 300
const RUN_THROUGH := 600
const BACK_WITHIN := 9000                           # a player who left the game and is back this soon finds the fight
const BACK_PAUSE := 900
const FALL := 150                                   # soldiers on their way down
const MARK := 90                                    # the mark on the ground before a shot from orbit lands
const FLED := 64                                    # a ship's "fled" is a tick times this, and a bit for each player it attacked
const ROUND := 30                                   # ships shoot once a second
const MOST_SHIPS := 8                               # one player's, over one planet
const MOST_PLATFORMS := 1

const DMG := [0, 42, 84]                            # a second, by kind
const HIT_BP := 7000                                # seven shots of ten hit
const SKY_DMG := 630                                # one shot of a sky launcher
const SHELL_DMG := 45                               # one shot at the ground
const SEE := 20                                     # tiles from one of his soldiers where a player may shoot
const FAIR := 1024 * 1000                           # Combat.damage_q counts in these
static var _one: Array = []                         # what one ship does to one, by kind and kind: from the numbers above, filled once

const MAX_PID := 6                                  # as in save_system.gd
const MAX_ROWS := 4096                              # far above what play can make: a save with more is broken
const E_BLOCKED := "Another player's ships stand in the way."
const E_NOT_YOURS := "That ship is not yours."
const E_NOT_UP := "That ship is not in orbit."
const E_STAYS := "A platform can't leave its planet."
const E_LEAVING := "That ship is already leaving."
const E_FALLING := "Its soldiers are on their way down."
const E_APART := "Pick ships over the same planet."
const E_FULL := "You already have 8 ships there."
const E_ONE := "You already have a platform there."
const E_NO_FIGHTER := "You need at least one fighter for that. Other ships can only help."
const E_NO_FOE := "Pick a player first."
const E_GONE := "That player is not in the game right now."
const E_PEACE := "You can't fight that player now."
const E_NO_TOWN := "You need a town of your own before you can do that."
const E_HOMELESS := "That player has no town right now."
const E_NEW := "That player's town is still new. Nobody can attack it yet."
const E_REST := "There was just a fight here. No new attack for 10 minutes after it."
const E_BUSY := "Too many planets are busy. Try again soon."
const E_EMPTY := "Nobody lives on that planet yet."
const E_FREE := "Nobody stops that ship."
const E_WRONG := "That kind of ship can't do that."
const E_NO_MEN := "There are no soldiers aboard."
const E_NO_ATTACK := "Start an attack with this ship first, and wait until the warning is over."
const E_NO_SHOTS := "This ship has no shots left."
const E_TOO_FAR := "You can only shoot near your own soldiers."
const E_ERA := "That player's town is still too young for this weapon."
const E_TWICE := "A shot is already on its way there."
const E_NONE_DOWN := "None of your soldiers are there."

## warn, end, off and rest are ticks of the Universe, 0 = none: the warning is over at `warn`, an attack at `end` (0 = it is
## a blockade), somebody left at `off`, the time of rest is over at `rest`.
var rows: Array = []                                # {body, by, foe, warn, end, off, rest}, by (body, by, foe)
var falls: Array = []                               # {ship, body, x, y, t}, by ship
var marks: Array = []                               # {body, by, foe, x, y, t}, by (body, t, by, x, y)

const ROW := ["body", "by", "foe", "warn", "end", "off", "rest"]
const FALLS := ["ship", "body", "x", "y", "t"]
const MARKS := ["body", "by", "foe", "x", "y", "t"]

func is_empty() -> bool:
	return rows.is_empty() and falls.is_empty() and marks.is_empty()

# --- Every tick (lane O1) ----------------------------------------------------------------------------------------------

## After Flights.fly(u), once a tick. Nobody up there = nothing to do.
static func tick(u) -> void:
	var up := false
	for r: Dictionary in u.fleet.rows:
		if int(r.ph) == Ships.Ph.ORBIT or r.has("exit"):
			up = true
			break
	if not up and u.orbit.is_empty():
		return
	if up:
		_exits(u)
	if not u.orbit.falls.is_empty():
		_falls_due(u)
	if not u.orbit.marks.is_empty():
		_marks_due(u)
	if u.tick % ROUND == 0 and not u.orbit.rows.is_empty():
		var ix := _index(u)
		var fights := {}                            # planet -> the rows that shoot now, in the order of the rows
		for r: Dictionary in u.orbit.rows.duplicate():
			if _watch(u, r, ix):
				if not fights.has(int(r.body)):
					fights[int(r.body)] = []
				fights[int(r.body)].append(r)
			if int(r.end) > 0:
				_ground(u, int(r.body), int(r.by), int(r.foe))
		for id: int in fights:                      # the rows are in planet order
			_shoot(u, id, fights[id], ix)

## The fleet as one round needs it, looked through once: {"over": planet -> groups in orbit, "groups": _group_key -> group,
## "through": planet -> ships that run past a blockade or left under fire, "late": planet -> ships pulled out of an attack less
## than LEAVE ago (_pull), wherever they were sent}. A group is the ships of one player over one planet
## with one task, foe and aim: [player, task, foe, aim, how many of each kind, ships]. Made anew each round and never kept. A
## row closed in this round leaves its groups as they are: without their row they only stand by.
static func _index(u) -> Dictionary:
	var over := {}
	var groups := {}
	var through := {}
	var late := {}
	var now: int = u.tick
	for s: Dictionary in u.fleet.rows:
		var ph: int = s.ph
		if ph == Ships.Ph.ORBIT:
			var to: int = s.to
			var pid: int = s.pid
			var kind: int = s.kind
			var task: int = s.get("task", 0)
			var foe: int = s.get("foe", -1)
			var aim: int = s.get("aim", 0)
			var key := (((to * 8 + pid) * 4 + task) * 8 + foe + 1) * 2 + aim      # _group_key, a call less for every ship
			var g = groups.get(key)
			if g == null:
				g = [pid, task, foe, aim, [0, 0, 0], []]
				groups[key] = g
				if not over.has(to):
					over[to] = []
				over[to].append(g)
			g[4][kind] += 1
			g[5].append(s)
			if s.has("fled"):
				_late_in(late, s, to, now)
		elif ph == Ships.Ph.WAY:
			if int(s.get("exit", 0)) > now:
				var id := _over(s, now)
				if not through.has(id):
					through[id] = []
				through[id].append(s)
			if s.has("fled"):
				_late_in(late, s, _over(s, now), now)
	return {"over": over, "groups": groups, "through": through, "late": late}

static func _late_in(late: Dictionary, s: Dictionary, id: int, now: int) -> void:
	if int(s.fled) / FLED <= now:
		s.erase("fled")
		return
	if not late.has(id):
		late[id] = []
	late[id].append(s)

## A ship told to come down out of an attack that runs: how many ticks it is still a target and has to wait. 0 = down it goes.
static func held(u, s: Dictionary) -> int:
	if not s.has("down") or not s.has("fled") or int(s.fled) / FLED <= u.tick:
		return 0
	for r: Dictionary in u.orbit.rows:
		if int(r.end) > 0 and int(r.body) == int(s.to) and int(r.by) == int(s.pid) and int(s.fled) >> int(r.foe) & 1 == 1 and _live(r):
			return int(s.fled) / FLED - u.tick
	return 0

## Its time is over: nobody's target any more, and from now on it waits for its place.
static func let_down(u, s: Dictionary) -> void:
	s.t1 = u.tick
	s.erase("fled")

## The planet a ship that flies is over: where it waits to come down, and until it is there the one it left. -1 = on the ground.
static func _over(s: Dictionary, now: int) -> int:
	if int(s.ph) == Ships.Ph.ORBIT:
		return int(s.to)
	return int(s.to if int(s.t1) <= now else s.from) if int(s.ph) == Ships.Ph.WAY else -1

## All of it as one number: players are 0 to 5, a foe may be -1, the aim is 0 or 1.
static func _group_key(id: int, by: int, task: int, foe: int, aim: int) -> int:
	return (((id * 8 + by) * 4 + task) * 8 + foe + 1) * 2 + aim

## Ships whose time to leave has come fly off. The mark of a ship that ran through goes once it has done its work.
static func _exits(u) -> void:
	for r: Dictionary in u.fleet.rows:
		if not r.has("exit") or int(r.exit) > u.tick:
			continue
		if int(r.ph) == Ships.Ph.ORBIT:
			var to := int(r.get("go", -1))
			if to >= 0 and u.fleet.launch(int(r.id), to, u.tick, u.trip_ticks(int(r.to), to)) == "":
				r["stay"] = 1                       # it stays up there too
			r.erase("exit")
			r.erase("go")
		elif int(r.ph) != Ships.Ph.WAY or int(r.t1) > u.tick:
			r.erase("exit")

## Soldiers whose fall is over step out. Somebody left meanwhile = they land all the same, unhurt. When there is no place
## for them they are aboard again in the same tick: never in both, never in neither.
static func _falls_due(u) -> void:
	if u.orbit.falls.is_empty():
		return
	var ship := {}                                  # looked up in one pass over the fleet, not one for every fall
	for f: Dictionary in u.orbit.falls:
		ship[int(f.ship)] = {}
	for r: Dictionary in u.fleet.rows:
		if ship.has(int(r.id)):
			ship[int(r.id)] = r
	for f: Dictionary in u.orbit.falls.duplicate():
		var r: Dictionary = ship[int(f.ship)]
		var gone := r.is_empty() or int(r.ph) != Ships.Ph.ORBIT or int(r.to) != int(f.body)
		if int(f.t) > u.tick and not gone:
			continue
		u.orbit.falls.erase(f)                      # the ship is lost, however that came: its soldiers with it
		var s = u.bodies.get(int(f.body))
		if gone or s == null or int(r.get("foe", -1)) < 0 or not r.load.has("squads"):
			continue
		var men: Array = r.load.squads
		r.load.erase("squads")
		var no := Drops.land(s, int(r.pid), int(r.foe), men, Vector2i(int(f.x), int(f.y)))
		if no == "" and not u.orbit.strikes(int(f.body), int(r.foe), int(r.pid)):
			_gives_up(u, int(f.body), int(r.pid), int(r.foe))
		if no != "":
			r.load["squads"] = men
			Flights.tell(u, int(r.pid), int(f.body), no)
		if int(r.get("task", 0)) != Task.ATTACK:
			r["foe"] = -1

## Shots from orbit land, but only while the attack they were fired in still runs, with a ship at it and both in the game. One that starts anew
## is never taken for it: its warning is far longer than MARK.
static func _marks_due(u) -> void:
	for m: Dictionary in u.orbit.marks.duplicate():
		var by := int(m.by)
		var foe := int(m.foe)
		var row := _find(u, int(m.body), by, foe)
		if row.is_empty() or int(row.end) <= u.tick or not _live(row) or not u.online(by) or not u.online(foe) or not _has_ship(u, row):
			u.orbit.marks.erase(m)
			continue
		if int(m.t) > u.tick:
			continue
		u.orbit.marks.erase(m)
		var s = u.bodies.get(int(m.body))
		if s != null and s.army != null and may_hurt(u, int(m.body), by, foe):
			if not u.orbit.strikes(int(m.body), foe, by):
				_gives_up(u, int(m.body), by, foe)
			s.army.shell_from_above(AD.player_faction(by), int(m.x) * Defs.SUB + Defs.SUB / 2,
				int(m.y) * Defs.SUB + Defs.SUB / 2, s.tick, SHELL_DMG * 1000, foe)

## Does player `by` attack `foe` over planet `id`, the first warning over? A pause doesn't end it.
func strikes(id: int, by: int, foe: int) -> bool:
	for r: Dictionary in rows:
		if int(r.body) == id and int(r.by) == by and int(r.foe) == foe:
			return int(r.rest) == 0 and _ran(r)
	return false

## On the ground those two are at war for as long as the attack runs or men of his are down (relations.came), or a shell from
## orbit would hurt nobody once the soldier who saw for it is dead. A player with a town there fights by the ordinary rules.
static func _ground(u, id: int, by: int, foe: int) -> void:
	var s = u.bodies.get(id)
	if s == null or s.relations == null:
		return                                      # asleep: grounds() as it wakes
	var on: bool = s.relations.came_on(by, foe)
	if u.orbit.strikes(id, by, foe):
		var p = s.player(by)
		if on or p == null or p.colony != null or not s.relations.live(foe):
			return
		s.relations.came_down(by, foe, u.online(by), s.tick)
	elif on and not (s.drops != null and s.drops.rows.any(func(q): return int(q.pid) == by and int(q.foe) == foe)):
		s.relations.came_gone(by, foe)
	else:
		return
	s._rel_sync()                                   # now, as a load does: who joins in between has the same tables

## Planet `id` is awake again: an attack over it may have ended meanwhile.
static func grounds(u, id: int) -> void:
	for by in MAX_PID:
		for foe in MAX_PID:
			if by != foe:
				_ground(u, id, by, foe)

# --- Rows: warning, fight, rest ----------------------------------------------------------------------------------------

static func _live(r: Dictionary) -> bool:
	return int(r.warn) == 0 and int(r.off) == 0 and int(r.rest) == 0

static func _find(u, id: int, by: int, foe: int) -> Dictionary:
	for r: Dictionary in u.orbit.rows:
		if int(r.body) == id and int(r.by) == by and int(r.foe) == foe:
			return r
	return {}

## A pact (home's table: it holds on every planet, also on one that sleeps), or PvP switched off: nothing may go on between
## these two. A shield or a new town only holds the fire.
static func _peace(u, a: int, b: int) -> bool:
	var rel = u.home.relations
	return not rel.pvp_setting or rel.difficulty == Defs.Difficulty.PEACEFUL or rel.pact_of(a, b) != 0

## One row, once a second. True = its ships shoot in this round; never in the one that ends the warning.
static func _watch(u, r: Dictionary, ix: Dictionary) -> bool:
	var by := int(r.by)
	var foe := int(r.foe)
	var id := int(r.body)
	if int(r.rest) > 0:
		if u.tick >= int(r.rest):
			u.orbit.rows.erase(r)
		return false
	if not u.online(by) or not u.online(foe):
		if int(r.off) == 0:
			_pause(u, r, foe if u.online(by) else by)
		elif u.tick - int(r.off) > BACK_WITHIN and u.online(foe):
			_close(u, r, ix)                        # the attacker is gone for good: he has to warn again
		return false
	if int(r.off) > 0:
		var off := int(r.off)
		var warn := int(r.warn)
		var quiet: int = WARN if u.tick - off > BACK_WITHIN else maxi(warn - off, BACK_PAUSE)
		if int(r.end) > 0:
			r.end = u.tick + quiet + maxi(0, int(r.end) - (warn if warn > 0 else off))
		r.warn = u.tick + quiet
		r.off = 0
		_say(u, r, "%s: everybody is back. No shots for %s." % [u.body_name(id), _span(quiet)])
		return false
	if _peace(u, by, foe):
		_close(u, r, ix)
		return false
	if int(r.end) > 0 and u.asleep(id):
		if not _can_wake(u, id) or u.open_body(id) == null:
			r.end = int(r.end) + ROUND
			if int(r.warn) > 0:
				r.warn = int(r.warn) + ROUND
			return false
	if int(r.warn) > 0:
		if u.tick >= int(r.warn):
			r.warn = 0
			_say(u, r, ("The fight over %s begins." if int(r.end) > 0 else "Ships close %s now.") % u.body_name(id))
		return false
	if (int(r.end) > 0 and u.tick >= int(r.end)) or not (_has_ship(u, r, false, ix) or _has_late(u, r, ix)):
		_close(u, r, ix)
		return false
	return true

## Player `gone` is out of the game: this row stands still from now on.
static func _pause(u, r: Dictionary, gone: int) -> void:
	r.off = maxi(1, u.tick)
	for pid: int in [int(r.by), int(r.foe)]:
		if pid != gone and u.online(pid):
			Flights.tell(u, pid, int(r.body), "%s left the game. You two don't shoot over %s now." % [_name(u, gone), u.body_name(int(r.body))])

## The host says a player left (universe.gd _tell_all). Noted here and not only once a second, or somebody who is back before
## the next round would get no quiet time. An attack that only had ships on their way out of it is over.
static func left_game(u, pid: int) -> void:
	_forget(u, pid)
	for r: Dictionary in u.orbit.rows.duplicate():
		if pid in [int(r.by), int(r.foe)] and int(r.off) == 0 and int(r.rest) == 0:
			if int(r.end) > 0 and _live(r) and not _has_ship(u, r):
				_close(u, r)
			else:
				_pause(u, r, pid)

## Nobody shoots any more at a ship of player `pid`, nor for him at one of the others, because it was in an attack.
static func _forget(u, pid: int) -> void:
	for s: Dictionary in u.fleet.rows:
		if s.has("fled"):
			var left := int(s.fled) & ~(1 << pid)
			if int(s.pid) == pid or left % FLED == 0:
				s.erase("fled")
			else:
				s["fled"] = left

## Player `pid` is out of the game for good (removed or banned; universe.gd _tell_all): whatever names him goes, soldiers on
## their way down are aboard again, and the ships that were busy with him stand by. Only the rest after an attack of his stays:
## it belongs to the player he attacked.
static func removed(u, pid: int) -> void:
	if pid <= 0:
		return                                      # the host's own towns stay, as in Rest.towns_home
	var busy := func(e: Dictionary) -> bool: return pid in [int(e.by), int(e.foe)]
	u.orbit.marks = u.orbit.marks.filter(func(m): return not busy.call(m))
	_forget(u, pid)
	for s: Dictionary in u.fleet.rows:
		if int(s.pid) == pid or int(s.get("foe", -1)) == pid:
			u.orbit.falls = u.orbit.falls.filter(func(f): return int(f.ship) != int(s.id))
			if s.has("task"):
				_stand(u, s)
	for r: Dictionary in u.orbit.rows.filter(busy):
		if int(r.rest) == 0:
			_close(u, r, {}, int(r.foe) != pid)
		if int(r.foe) == pid:
			u.orbit.rows.erase(r)

## "10 minutes", "8:20 minutes" or "30 seconds".
static func _span(ticks: int) -> String:
	var s := ticks / 30
	if s < 60:
		return "%d seconds" % s
	return "%d minutes" % (s / 60) if s % 60 == 0 else "%d:%02d minutes" % [s / 60, s % 60]

## Does a ship that can shoot still do what the row says? A platform alone may go on with it, but only a fighter starts one.
## In a round the index `ix` knows; an order looks for itself.
static func _has_ship(u, r: Dictionary, fighter := false, ix := {}) -> bool:
	var task: int = Task.ATTACK if int(r.end) > 0 else Task.BLOCK
	if not ix.is_empty():
		for aim in 2:
			var g = ix.groups.get(_group_key(int(r.body), int(r.by), task, int(r.foe), aim))
			if g != null and (g[4][Ships.Kind.FIGHTER] > 0 or (not fighter and g[4][Ships.Kind.PLATFORM] > 0)):
				return true
		return false
	for s: Dictionary in u.fleet.rows:
		if _does(s, int(r.body), int(r.by), task, int(r.foe)) and (int(s.kind) == Ships.Kind.FIGHTER if fighter else DMG[int(s.kind)] > 0):
			return true
	return false

static func _does(s: Dictionary, id: int, by: int, task: int, foe: int) -> bool:
	return int(s.ph) == Ships.Ph.ORBIT and int(s.to) == id and int(s.pid) == by and int(s.get("task", 0)) == task and int(s.get("foe", -1)) == foe

## Has this attack got past its first warning? Until then all of ATTACK_MAX lies behind the warning; a pause after that keeps
## only the time that was left.
static func _ran(r: Dictionary) -> bool:
	return int(r.end) > 0 and (int(r.warn) == 0 or int(r.end) - int(r.warn) < ATTACK_MAX)

## The row is over: his ships only stand by. After an attack that ran, however it ends, nobody may start a new one against that
## player there for a while; somebody else's that runs, or was told, goes on. `rest` false: that player is gone himself.
static func _close(u, r: Dictionary, ix := {}, rest := true) -> void:
	var attack := int(r.end) > 0
	rest = rest and _ran(r)
	var ships: Array = u.fleet.rows
	if not ix.is_empty():
		ships = []
		for g: Array in ix.over.get(int(r.body), []):
			ships.append_array(g[5])
	for s: Dictionary in ships:
		if _does(s, int(r.body), int(r.by), Task.ATTACK if attack else Task.BLOCK, int(r.foe)):
			_stand(u, s)
	_say(u, r, ("The attack over %s is over." if attack else "%s is open again.") % u.body_name(int(r.body)) \
		+ (" No new attack for %s." % _span(REST) if rest else ""))
	if rest:
		r.warn = 0
		r.end = 0
		r.off = 0
		r.rest = u.tick + REST
	else:
		u.orbit.rows.erase(r)
	if attack:
		_ground(u, int(r.body), int(r.by), int(r.foe))

## Before ship `s` gets an order that takes it out of an attack that runs: those it attacked may shoot at it for LEAVE more, on
## the ground too, and the attack is not over before that. It shoots at them no more. The mark stays on the ship on its way down
## and back up again; it goes when its time is over or the ship stands on the ground.
static func _pull(u, s: Dictionary, task := Task.STAND, foe := -1) -> void:
	var was := int(s.get("foe", -1))
	if int(s.get("task", 0)) != Task.ATTACK or (task == Task.ATTACK and foe == was):
		return
	var r := _find(u, int(s.to), int(s.pid), was)
	if r.is_empty() or int(r.end) == 0 or not _live(r):
		return                                      # nobody has shot yet, or nobody may now
	var old := int(s.get("fled", 0))
	s["fled"] = (u.tick + LEAVE) * FLED + ((old % FLED if old / FLED > u.tick else 0) | 1 << was)

## Is a ship that was pulled out of this attack still a target for it?
static func _has_late(u, r: Dictionary, ix := {}) -> bool:
	if int(r.end) == 0 or not _live(r):
		return false
	for s: Dictionary in (u.fleet.rows if ix.is_empty() else ix.late.get(int(r.body), [])):
		if s.has("fled") and int(s.pid) == int(r.by) and _over(s, u.tick) == int(r.body) \
				and int(s.fled) / FLED > u.tick and int(s.fled) >> int(r.foe) & 1 == 1:
			return true
	return false

## He gives this one up himself: all his ships in it stop, and it is over as soon as none of them is a target any more.
static func _break_off(u, r: Dictionary) -> void:
	if int(r.end) > 0:
		for s: Dictionary in u.fleet.rows:
			if _does(s, int(r.body), int(r.by), Task.ATTACK, int(r.foe)):
				_pull(u, s)
				_stand(u, s)
	if not _has_late(u, r):
		_close(u, r)

static func _stand(u, s: Dictionary) -> void:
	s["task"] = Task.STAND
	if not _falling(u, int(s.id)):                  # soldiers on their way down still need to know against whom
		s["foe"] = -1

## After an order or a loss: rows of player `by` over planet `id` that have no ship left are over. In the warning, and when
## he himself took a fighter out of it (`pulled`, see _job), there must still be a fighter; one lost in the fight is no end.
static func _tidy(u, id: int, by: int, pulled: Array = [], ix := {}) -> void:
	for r: Dictionary in u.orbit.rows.duplicate():
		if int(r.body) != id or int(r.by) != by or int(r.rest) > 0:
			continue
		var his: bool = [Task.ATTACK if int(r.end) > 0 else Task.BLOCK, int(r.foe)] in pulled
		if _has_ship(u, r, int(r.warn) > 0 or his, ix):
			continue
		if his:
			_break_off(u, r)
		elif not _has_late(u, r, ix):
			_close(u, r, ix)

## What a ship does and against whom, as _tidy asks for it.
static func _job(s: Dictionary) -> Array:
	return [int(s.get("task", 0)), int(s.get("foe", -1))]

static func _name(u, pid: int) -> String:
	var p = u.home.player(pid)
	return String(p.name) if p != null and String(p.name) != "" else "Player %d" % (pid + 1)

static func _say(u, r: Dictionary, text: String) -> void:
	for pid: int in [int(r.by), int(r.foe)]:
		if u.online(pid):
			Flights.tell(u, pid, int(r.body), text)

static func _falling(u, ship: int) -> bool:
	return u.orbit.falls.any(func(f): return int(f.ship) == ship)

## Is there room for planet `id` to be awake? It counts as one of those away from home, those that give way do not.
static func _can_wake(u, id: int) -> bool:
	if id == u.HOME or u.awake(id) or (u.asleep(id) and int(u.naps[id].wake) >= 0):
		return true
	var busy := {}
	for b: int in u.ids + u.naps.keys().filter(func(n): return int(u.naps[n].wake) >= 0):
		if b != u.HOME and not u.yields(b):
			busy[b] = true
	for s: Dictionary in u.fleet.rows:
		if int(s.ph) == Ships.Ph.WAY and int(s.to) != u.HOME:
			busy[int(s.to)] = true
	return busy.has(id) or busy.size() < u.AWAY_PER_WORLD

# --- One round of shots ------------------------------------------------------------------------------------------------

## Every ship over planet `id` shoots once, all at the same moment: what they do is added up and taken off together.
static func _shoot(u, id: int, fights: Array, ix: Dictionary) -> void:
	var over: Array = ix.over.get(id, [])
	var through: Array = ix.through.get(id, [])
	var attacks := {}                               # _pair(by, foe) of each attack that runs and may do harm
	var blocks := {}
	var hunted := {}                                # _pair(by, foe) of each attack whose foe may shoot back
	if _one.is_empty():
		_one = DMG.map(func(n: int) -> Array: return Ships.HP_MAX.map(func(hp: int) -> int: return Combat.damage_q(n * 1000, HIT_BP, 100, 0, 1000, hp * 1000) if n > 0 else 0))
	for r: Dictionary in fights:                    # may_hurt, but that both are in the game _watch has just seen
		var by := int(r.by)
		var foe := int(r.foe)
		if int(r.end) > 0:
			if _at_war(u, by, foe) and not _new_there(u, id, foe):
				attacks[_pair(by, foe)] = true
			if _at_war(u, foe, by) and not _new_there(u, id, by):
				hunted[_pair(by, foe)] = true
		elif _at_war(u, by, foe) and not _new_there(u, id, foe):
			blocks[_pair(by, foe)] = true
	var fleets := {}                                # player -> his ships there
	var against := {}                               # player -> the ships that attack him and may be shot at for it
	for g: Array in over:
		if not fleets.has(g[0]):
			fleets[g[0]] = []
		fleets[g[0]].append_array(g[5])
		if g[1] == Task.ATTACK and hunted.has(_pair(g[0], g[2])):
			if not against.has(g[2]):
				against[g[2]] = []
			against[g[2]].append_array(g[5])
	for s: Dictionary in ix.late.get(id, []):       # and those that just stopped, but each only once
		for foe in MAX_PID:
			if int(s.fled) >> foe & 1 == 1 and hunted.has(_pair(int(s.pid), foe)) and _job(s) != [Task.ATTACK, foe]:
				if not against.has(foe):
					against[foe] = []
				against[foe].append(s)
	var hurt := {}                                  # ship id -> damage, in 1/FAIR of a point
	var ship := {}                                  # ship id -> its row, of those that are hit
	var hits := {}                                  # _pair(who, whom)
	for g: Array in over:                           # ships of one group shoot at the same one
		if g[4][Ships.Kind.FIGHTER] == 0 and g[4][Ships.Kind.PLATFORM] == 0:
			continue
		var pid: int = g[0]
		var foe: int = g[2]
		var aim: int = g[3]
		var to := {}
		if g[1] == Task.ATTACK and attacks.has(_pair(pid, foe)):
			to = _pick(fleets.get(foe, []), aim)
		elif g[1] == Task.BLOCK and blocks.has(_pair(pid, foe)):
			to = _pick(through.filter(func(o): return int(o.pid) == foe), aim)
		if to.is_empty():                           # else they shoot back at those who attack their owner
			to = _pick(against.get(pid, []), aim)
		if to.is_empty():
			continue
		var sum: int = hurt.get(int(to.id), 0)
		var at: int = to.kind
		sum += g[4][1] * _one[1][at] + g[4][2] * _one[2][at]     # transports have no guns
		hurt[int(to.id)] = sum
		ship[int(to.id)] = to
		hits[_pair(pid, int(to.pid))] = true
	_launchers(u, id, against, hurt, ship, hits)
	var pairs := hits.keys()
	pairs.sort()
	for p: int in pairs:
		_hit(u, id, p / 8, p % 8, hunted.has(_pair(p % 8, p / 8)))
	var ids := hurt.keys()
	ids.sort()
	for i: int in ids:
		_take(u, ship[i], hurt[i] / FAIR, id, ix)

static func _pair(a: int, b: int) -> int:
	return a * 8 + b

## Ships of `a` hit one of `b` over planet `id`. The home world writes it down, if both have a town there.
static func _hit(u, id: int, a: int, b: int, back: bool) -> void:
	var rel = u.home.relations
	if rel.live(a) and rel.live(b):
		rel.pvp_hit(a, b, u.tick)
	if not back:
		_gives_up(u, id, a, b)

## Who shoots first gives up the protection of his own new towns: the one at home, and the one on the planet he attacks `b` over
## or on, else he would shoot from under it and nobody could shoot back. Each goes by its own planet's clock.
static func _gives_up(u, id: int, a: int, b: int) -> void:
	for s in [u.home, u.bodies.get(id)]:
		if s != null and s.relations.protected(a, s.tick) and not s.relations.retaliating(a, b, s.tick):
			s.relations.pvp_seen = true             # (from here on the save and the hash hold it)
			s.relations.cols[a * Relations.K_N + Relations.K_PROT_UNTIL] = s.tick
	if u.asleep(id) and a in u.naps[id]["new"]:     # it sleeps on: its row says it, and it holds as it wakes (rest.gd wake)
		u.naps[id]["new"] = u.naps[id]["new"].filter(func(pid): return int(pid) != a)

## Sky launchers on the ground shoot at the ships that attack their owner, at transports first: those carry soldiers.
static func _launchers(u, id: int, against: Dictionary, hurt: Dictionary, ship: Dictionary, hits: Dictionary) -> void:
	var s = u.bodies.get(id)
	if s == null or s.defences == null:
		return
	var owners := against.keys()
	owners.sort()
	for pid: int in owners:                         # nobody to shoot at = not asked, no round is wasted
		var left: Array = against[pid].duplicate()
		for i in s.defences.sky_shots(pid, s.tick):
			var to := _pick(left, 1)
			if to.is_empty():
				break
			hurt[int(to.id)] = hurt.get(int(to.id), 0) + SKY_DMG * FAIR
			ship[int(to.id)] = to
			hits[_pair(pid, int(to.pid))] = true
			if hurt[int(to.id)] >= health(to) * FAIR:
				left.erase(to)

## The one to shoot at: the wanted kind first, then the weakest, then the oldest. {} = nobody.
static func _pick(list: Array, aim: int) -> Dictionary:
	var best := {}
	var low := 1 << 62
	for s: Dictionary in list:                      # all three as one number: kind, health (below 2^20), id (below 2^40)
		var kind: int = s.kind
		var at: int = (int(s.get("hp", Ships.HP_MAX[kind])) << 40) + int(s.id)
		if (DMG[kind] > 0) == (aim == 1):
			at += 1 << 60
		if at < low:
			low = at
			best = s
	return best

static func health(s: Dictionary) -> int:
	return int(s.get("hp", Ships.HP_MAX[int(s.kind)]))

## A ship is hit. At nothing left it is lost in this very tick, with its soldiers and goods; a hero always gets home.
static func _take(u, s: Dictionary, n: int, id: int, ix := {}) -> void:
	if n <= 0:
		return
	var left := health(s) - n
	s["hp"] = maxi(1, left)
	if left > 0:
		return
	var pid := int(s.pid)
	var ship := int(s.id)
	var fall: Array = u.orbit.falls.filter(func(f): return int(f.ship) == ship)
	if Flights.lose(u, ship) != "":
		return                                      # it hangs on with one point and is hit again next second
	for f: Dictionary in fall:
		u.orbit.falls.erase(f)
	if not ix.is_empty():
		ix.late.get(id, []).erase(s)
		for g: Array in ix.over.get(id, []):
			if g[5].has(s):
				g[5].erase(s)
				g[4][int(s.kind)] -= 1
				break
	for p in u.home.players:
		if u.online(int(p.pid)):
			Flights.tell(u, int(p.pid), -1, "%s lost a ship over %s." % [_name(u, pid), u.body_name(id)])
	_tidy(u, id, pid, [], ix)

## True while planet `id` may not fall asleep: soldiers or shots are on their way down, or a warning or a fight runs and
## both players are in the game. Ships in orbit and a quiet blockade do not keep it awake.
static func needs(u, id: int) -> bool:
	for f: Dictionary in u.orbit.falls:
		if int(f.body) == id:
			return true
	for m: Dictionary in u.orbit.marks:
		if int(m.body) == id:
			return true
	for r: Dictionary in u.orbit.rows:
		if int(r.body) == id and (int(r.warn) > 0 or int(r.end) > u.tick) and u.online(int(r.by)) and u.online(int(r.foe)):
			return true
	return false

## Ship row `r` can't come down on the planet it flies to: somebody's ships stand in its way. Who asks for many ships at once gives
## a `seen` of his own, which keeps the answer for each planet and player: 40 that wait look through the fleet once, not 40 times.
static func blocked(u, r: Dictionary, seen = null) -> bool:
	if u.orbit.rows.is_empty() or int(r.ph) != Ships.Ph.WAY or int(r.t1) > u.tick or (r.has("exit") and int(r.exit) <= u.tick):
		return false
	if seen == null:
		return _closed(u, int(r.to), int(r.pid))
	var key := _pair(int(r.to), int(r.pid))
	if not seen.has(key):
		seen[key] = _closed(u, int(r.to), int(r.pid))
	return seen[key]

## Do somebody's ships keep player `pid` from landing on planet `id`?
static func _closed(u, id: int, pid: int) -> bool:
	for o: Dictionary in u.orbit.rows:
		if int(o.body) == id and int(o.foe) == pid and int(o.end) == 0 and _live(o) and _has_ship(u, o) and may_hurt(u, id, int(o.by), pid):
			return true
	return false

## May player `a` shoot at player `b` from orbit now?
static func may_fight(u, a: int, b: int) -> bool:
	return a != b and u.online(a) and u.online(b) and _at_war(u, a, b)

## The same, but that both are in the game. The rules are those of the home world, which knows only who has a town there:
## for anybody else they are asked one by one, and a town on any other planet will do.
static func _at_war(u, a: int, b: int) -> bool:
	var rel = u.home.relations
	if rel.live(a) and rel.live(b):
		return rel.can_damage(a, b, u.tick)
	return a != b and u.tick >= rel.armed_at and not _peace(u, a, b) and not rel.protected(b, u.tick) \
		and not _shield(u, a) and not _shield(u, b) and _settled(u, a) and _settled(u, b)

## Is he sheltered because he was away? Without a town at home his clock there goes on only while the home world needs it:
## one that stands still at "out of the game" says nothing.
static func _shield(u, pid: int) -> bool:
	var rel = u.home.relations
	return rel.shielded(pid, u.tick) and (rel.is_on(pid) or rel.keeps_clock(pid))

## Has he a town, on any planet?
static func _settled(u, pid: int) -> bool:
	return u.home.relations.live(pid) or u.planets_of(pid).any(func(id: int) -> bool: return id != u.HOME)

## And over planet `id`: a town there may still be new, although his first one is not.
static func may_hurt(u, id: int, a: int, b: int) -> bool:
	return may_fight(u, a, b) and not _new_there(u, id, b)

## A planet that sleeps is not woken for it: its row says whose town was still new, and its clock, which this time goes by,
## stands still until it wakes (rest.gd put_to_sleep).
static func _new_there(u, id: int, b: int) -> bool:
	var s = u.bodies.get(id)
	if s == null and u.asleep(id):
		return b in u.naps[id]["new"]
	return s != null and id != u.HOME and s.relations.protected(b, s.tick) and u.population(b, id) >= 0

# --- Orders (lanes O1, O3, O4) -----------------------------------------------------------------------------------------

## Why player `pid` can't give the order `cmd` now, "" = he can. Only looks: the screen shows the same sentence.
static func why(u, pid: int, cmd: Dictionary) -> String:
	match String(cmd.type):
		"orbit_go":
			return _why_go(u, pid, cmd)
		"orbit_task":
			return _why_task(u, pid, cmd)
		"orbit_drop":
			return _why_drop(u, pid, cmd)
		"orbit_fire":
			return _why_fire(u, pid, cmd)
		"orbit_lift":
			return _why_lift(u, pid, cmd)
	return Flights.E_BAD

## His ship `id` stands by over a planet and is free to do something.
static func _why_ship(u, pid: int, id: int, kind := -1) -> String:
	var r: Dictionary = u.fleet.ship(id)
	if r.is_empty():
		return Ships.E_NO_SHIP
	if int(r.pid) != pid:
		return E_NOT_YOURS
	if int(r.ph) != Ships.Ph.ORBIT:
		return E_NOT_UP
	if kind >= 0 and int(r.kind) != kind:
		return E_WRONG
	if r.has("exit"):
		return E_LEAVING
	return E_FALLING if _falling(u, id) else ""

## Is it an order up from the ground: from a pad, or with a ship of his that stands on one?
static func _grounded(u, pid: int, cmd: Dictionary) -> bool:
	if cmd.has("pad"):
		return true
	var r: Dictionary = u.fleet.ship(int(cmd.ship))
	return not r.is_empty() and int(r.pid) == pid and int(r.ph) == Ships.Ph.LOADING

static func _why_go(u, pid: int, cmd: Dictionary) -> String:
	if _grounded(u, pid, cmd):
		return Flights.up_error(u, pid, cmd)
	var no := _why_ship(u, pid, int(cmd.ship))
	if no != "":
		return no
	var r: Dictionary = u.fleet.ship(int(cmd.ship))
	var to := int(cmd.to)
	if int(r.kind) == Ships.Kind.PLATFORM:
		return E_STAYS
	if to == int(r.to):
		return Ships.E_SAME
	if to < 0 or to != (u.target() if int(r.to) == u.HOME else u.HOME):
		return Flights.E_TOO_FAR
	return room_error(u, pid, to, int(r.kind))

## May one more ship of his go up over planet `to`? Those on their way there count, and those told to go there or to leave it.
## One on its way down counts too: when its pad is taken it goes back up.
static func room_error(u, pid: int, to: int, kind: int) -> String:
	var platform := kind == Ships.Kind.PLATFORM
	var n := 0
	for r: Dictionary in u.fleet.rows:
		if int(r.pid) == pid and (int(r.kind) == Ships.Kind.PLATFORM) == platform:
			if (int(r.ph) == Ships.Ph.ORBIT and int(r.get("go", r.to)) == to) or (int(r.ph) == Ships.Ph.WAY and int(r.to) == to and (r.has("stay") or r.has("down"))) \
					or (int(r.ph) == Ships.Ph.ORBIT and int(r.to) == to and r.has("go")):
				n += 1
	if platform:
		return E_ONE if n >= MOST_PLATFORMS else ""
	return E_FULL if n >= MOST_SHIPS else ""

static func _why_task(u, pid: int, cmd: Dictionary) -> String:
	var task := int(cmd.task)
	var foe := int(cmd.foe)
	if task == Task.RUN:
		return _why_run(u, pid, cmd.ships)
	var id := -1
	var fighter := false
	for ship in cmd.ships:
		var no := _why_ship(u, pid, int(ship))
		if no != "":
			return no
		var r: Dictionary = u.fleet.ship(int(ship))
		if id >= 0 and int(r.to) != id:
			return E_APART
		id = int(r.to)
		fighter = fighter or int(r.kind) == Ships.Kind.FIGHTER
	if task == Task.STAND:
		return ""
	if foe < 0 or foe == pid or u.home.player(foe) == null:
		return E_NO_FOE
	var old := _find(u, id, pid, foe)
	var joins: bool = not old.is_empty() and int(old.rest) == 0 and (int(old.end) > 0) == (task == Task.ATTACK) and _has_ship(u, old)
	if not fighter and not joins:                   # a transport or a platform may join what goes on already
		return E_NO_FIGHTER
	if not u.online(foe):
		return E_GONE
	if u.home.relations.protected(foe, u.tick) or _new_there(u, id, foe):
		return E_NEW
	if not _settled(u, pid):
		return E_NO_TOWN
	if not _settled(u, foe):
		return E_HOMELESS
	if not may_fight(u, pid, foe):
		return E_PEACE
	for r: Dictionary in u.orbit.rows:              # rest stops what is new; his own fight that runs still takes ships in
		if not joins and int(r.body) == id and int(r.foe) == foe and int(r.rest) > u.tick:
			return E_REST
	if not u.awake(id) and not u.asleep(id):
		return E_EMPTY                              # nobody has ever set foot on it: there is nothing to fight for
	return E_BUSY if task == Task.ATTACK and not _can_wake(u, id) else ""

static func _why_run(u, pid: int, ships: Array) -> String:
	for ship in ships:
		var r: Dictionary = u.fleet.ship(int(ship))
		if r.is_empty():
			return Ships.E_NO_SHIP
		if int(r.pid) != pid:
			return E_NOT_YOURS
		if r.has("exit"):
			return E_LEAVING
		if not blocked(u, r):
			return E_FREE
		if not _can_wake(u, int(r.to)):
			return E_BUSY
	return ""

## The attack this ship is part of, {} = none that runs now.
static func _attack_of(u, r: Dictionary) -> Dictionary:
	if int(r.get("task", 0)) != Task.ATTACK:
		return {}
	var row := _find(u, int(r.to), int(r.pid), int(r.get("foe", -1)))
	return row if not row.is_empty() and int(row.end) > u.tick and _live(row) and u.awake(int(r.to)) \
		and may_hurt(u, int(r.to), int(row.by), int(row.foe)) else {}

static func _why_drop(u, pid: int, cmd: Dictionary) -> String:
	var no := _why_ship(u, pid, int(cmd.ship), Ships.Kind.TRANSPORT)
	if no != "":
		return no
	var r: Dictionary = u.fleet.ship(int(cmd.ship))
	if Manifest.soldiers_in(r.load) == 0:
		return E_NO_MEN
	if _attack_of(u, r).is_empty():
		return E_NO_ATTACK
	return Drops.error(u.bodies[int(r.to)], pid, int(cmd.x), int(cmd.y), int(r.foe))

static func _why_fire(u, pid: int, cmd: Dictionary) -> String:
	var no := _why_ship(u, pid, int(cmd.ship), Ships.Kind.FIGHTER)
	if no != "":
		return no
	var r: Dictionary = u.fleet.ship(int(cmd.ship))
	if int(r.get("sh", 0)) >= Ships.SHOTS[int(r.kind)]:
		return E_NO_SHOTS
	var row := _attack_of(u, r)
	if row.is_empty():
		return E_NO_ATTACK
	var s = u.bodies[int(r.to)]
	var x := posmod(int(cmd.x), Defs.WORLD_W)
	if not _seen(s.army, pid, x, int(cmd.y)):
		return E_TOO_FAR
	if _era(s, int(row.foe)) <= _era(s, pid) - Combat.ERA_GAP:
		return E_ERA
	var shot := _shot(u, r, cmd)
	return E_TWICE if u.orbit.marks.any(func(m): return MARKS.all(func(k): return k == "foe" or int(m[k]) == int(shot[k]))) else ""

static func _shot(u, r: Dictionary, cmd: Dictionary) -> Dictionary:
	return {"body": int(r.to), "by": int(r.pid), "foe": int(r.foe), "x": posmod(int(cmd.x), Defs.WORLD_W), "y": int(cmd.y), "t": u.tick + MARK}

## His town's age here, read straight from the town. Never by the army's note of this tick (combat.gd _era_pid): the screen asks too, and
## an order earlier in the same tick may change it. A machine that looked first would then answer the order in another way.
static func _era(s, pid: int) -> int:
	var p = s.player(pid)
	return p.colony.tech.era() if p != null and p.colony != null else 0

## Is a soldier of his on his feet within SEE tiles?
static func _seen(A, pid: int, x: int, y: int) -> bool:
	if A == null:
		return false
	var f := AD.player_faction(pid)
	for i in A.n:
		if A.faction[i] == f and A.state[i] != AD.St.FREE and A.state[i] != AD.St.DOWNED and _near(A, i, x, y, SEE):
			return true
	return false

static func _near(A, i: int, x: int, y: int, far: int) -> bool:
	var dx := absi(A.x[i] / Defs.SUB - x)
	dx = mini(dx, Defs.WORLD_W - dx)
	var dy := absi(A.y[i] / Defs.SUB - y)
	return dx * dx + dy * dy <= far * far

static func _why_lift(u, pid: int, cmd: Dictionary) -> String:
	var no := _why_ship(u, pid, int(cmd.ship), Ships.Kind.TRANSPORT)
	if no != "":
		return no
	var r: Dictionary = u.fleet.ship(int(cmd.ship))
	var s = u.bodies.get(int(r.to))
	var row := Drops.row_at(s, pid, int(cmd.x), int(cmd.y))
	return Drops.up_error(s, pid, row, r.load) if row >= 0 else E_NONE_DOWN      # whom it would take, by the room there is

## The whole answer to an order, its shape first: a broken one never reaches why().
static func refusal(u, pid: int, cmd: Dictionary) -> String:
	var bad := CmdCheck.refusal(cmd)
	return bad if bad != "" else why(u, pid, cmd)

## One order every machine agreed on, as Flights.order. Refused = nothing changes and its player is told why.
static func order(u, cmd: Dictionary) -> void:
	var pid := 0
	if cmd.get("by") != null:
		pid = Flights.whole(cmd.by)
	if pid < 0 or pid >= u.home.players.size():
		return
	if not u.online(pid):
		u.left[pid] = 0                 # it waited for a planet to wake, and he is gone
		return
	var no := refusal(u, pid, cmd)
	if no != "":
		Flights.refuse(u, pid, u.body_of(cmd) if cmd.has("body") or cmd.has("pad") else -1, no)
		return
	match String(cmd.type):
		"orbit_go":
			_go(u, pid, cmd)
		"orbit_task":
			_task(u, pid, cmd)
		"orbit_drop":
			_add(u.orbit.falls, {"ship": int(cmd.ship), "body": int(u.fleet.ship(int(cmd.ship)).to), "x": posmod(int(cmd.x), Defs.WORLD_W), "y": int(cmd.y), "t": u.tick + FALL}, ["ship"])
		"orbit_fire":
			var r: Dictionary = u.fleet.ship(int(cmd.ship))
			r["sh"] = int(r.get("sh", 0)) + 1
			_add(u.orbit.marks, _shot(u, r, cmd), ["body", "t", "by", "x", "y"])
		"orbit_lift":
			var r: Dictionary = u.fleet.ship(int(cmd.ship))
			var s = u.bodies[int(r.to)]
			var left := Drops.lift(s, pid, Drops.row_at(s, pid, int(cmd.x), int(cmd.y)), r.load)       # all or nothing
			if left != "":
				Flights.refuse(u, pid, int(r.to), left)

## Into its place in a list that is always in order.
static func _add(list: Array, e: Dictionary, by_keys: Array) -> void:
	var key := by_keys.map(func(k: String) -> int: return int(e[k]))
	var i := 0
	while i < list.size() and by_keys.map(func(k: String) -> int: return int(list[i][k])) < key:
		i += 1
	list.insert(i, e)

static func _go(u, pid: int, cmd: Dictionary) -> void:
	if _grounded(u, pid, cmd):
		var left := Flights.up(u, pid, cmd)
		if left != "":
			Flights.refuse(u, pid, u.body_of(cmd) if cmd.has("pad") else -1, left)
		return
	var r: Dictionary = u.fleet.ship(int(cmd.ship))
	leaves(u, r)
	r["exit"] = u.tick + LEAVE
	r["go"] = int(cmd.to)

## Ship `r` stops what it does up there, because it was told to fly off or to come down (flights.gd calls it too, before the
## ship moves). Whom it attacked may shoot at it for LEAVE more: no order is a way out of the fire.
static func leaves(u, r: Dictionary) -> void:
	var pulled := [_job(r)] if int(r.kind) == Ships.Kind.FIGHTER else []
	_pull(u, r)
	_stand(u, r)
	_tidy(u, int(r.to), int(r.pid), pulled)

static func _task(u, pid: int, cmd: Dictionary) -> void:
	var task := int(cmd.task)
	var ships: Array = cmd.ships.map(func(id): return u.fleet.ship(int(id)))
	if task == Task.RUN:
		for r: Dictionary in ships:
			if u.asleep(int(r.to)):
				u.open_body(int(r.to))
			r["exit"] = u.tick + RUN_THROUGH
		return
	var id := int(ships[0].to)
	var foe := int(cmd.foe) if task != Task.STAND else -1
	if task == Task.BLOCK:                          # an attack that ran ends with a rest for the other one: no new blockade either
		var old := _find(u, id, pid, foe)
		if not old.is_empty() and _ran(old):
			_break_off(u, old)
			return
	var pulled := []
	for r: Dictionary in ships:
		if int(r.kind) == Ships.Kind.FIGHTER:
			pulled.append(_job(r))
		_pull(u, r, task, foe)
		r["task"] = task
		r["foe"] = foe
		r["aim"] = int(cmd.aim)
	if foe >= 0:
		_warn(u, id, pid, foe, task == Task.ATTACK)
	_tidy(u, id, pid, pulled)

## The warning before the first shot. More ships for a fight that has been told do not start it again; a blockade that
## becomes an attack, or the other way round, does, with all his ships there.
static func _warn(u, id: int, by: int, foe: int, attack: bool) -> void:
	var r := _find(u, id, by, foe)
	if not r.is_empty() and int(r.rest) == 0 and (int(r.end) > 0) == attack:
		return
	for s: Dictionary in u.fleet.rows:
		if _does(s, id, by, Task.BLOCK if attack else Task.ATTACK, foe):
			s["task"] = Task.ATTACK if attack else Task.BLOCK
	if r.is_empty():
		r = {"body": id, "by": by, "foe": foe, "warn": 0, "end": 0, "off": 0, "rest": 0}
		_add(u.orbit.rows, r, ["body", "by", "foe"])
	r.warn = u.tick + WARN
	r.end = u.tick + WARN + ATTACK_MAX if attack else 0
	r.off = 0
	r.rest = 0
	var where: String = u.body_name(id)
	Flights.tell(u, foe, id, ("%s attacks your ships over %s in %s." if attack else "%s closes %s to your ships in %s.") % [_name(u, by), where, _span(WARN)])
	Flights.tell(u, by, id, ("%s was warned. Your attack over %s begins in %s." if attack else "%s was warned. Your ships close %s in %s.") % [_name(u, foe), where, _span(WARN)])

# --- Save / hash -------------------------------------------------------------------------------------------------------

## {} when nothing goes on, so a save without orbit reads as it always did.
func to_dict() -> Dictionary:
	if is_empty():
		return {}
	return {"rows": rows.duplicate(true), "falls": falls.duplicate(true), "marks": marks.duplicate(true)}

func from_dict(d: Dictionary) -> void:
	rows = _read(d.get("rows", []), ROW)
	falls = _read(d.get("falls", []), FALLS)
	marks = _read(d.get("marks", []), MARKS)

## JSON turns whole numbers into floats: back to ints, the keys in one order.
static func _read(list: Array, keys: Array) -> Array:
	var out := []
	for e: Dictionary in list:
		var r := {}
		for k: String in keys:
			r[k] = int(e[k])
		out.append(r)
	return out

func canonical() -> Array:
	return [_flat(rows, ROW), _flat(falls, FALLS), _flat(marks, MARKS)]

static func _flat(list: Array, keys: Array) -> Array:
	return list.map(func(r: Dictionary) -> Array: return keys.map(func(k: String) -> int: return int(r[k])))

## What is wrong with the orbit part of a save, "" = fine. `sp` is the whole "space" part, its planets and ships checked
## before: a row must name a planet the save has, and a fall a ship that is over that planet.
static func problem(sp: Dictionary) -> String:
	const BAD := "bad orbit in the save"
	const BAD_SHIP := "bad ships in the save"
	var d = sp.get("orbit", {})
	if typeof(d) != TYPE_DICTIONARY:
		return BAD
	var known := {0: true}
	for part: String in ["bodies", "naps"]:
		var list = sp.get(part, [])
		for e in (list if typeof(list) == TYPE_ARRAY else []):
			if typeof(e) == TYPE_ARRAY and not e.is_empty() and _whole(e[0]):
				known[int(e[0])] = true
	var over := {}                                  # ship id -> the planet it is over
	var many := {}                                  # [planet, player, is it a platform] -> how many there
	for r: Dictionary in sp.get("fleet", {}).get("rows", []):
		if not _ship_ok(r):
			return BAD_SHIP
		if int(r.ph) == Ships.Ph.ORBIT:
			over[int(r.id)] = int(r.to)
			var one := [int(r.to), int(r.pid), int(r.kind) == Ships.Kind.PLATFORM]
			many[one] = many.get(one, 0) + 1
			if many[one] > (MOST_PLATFORMS if one[2] else MOST_SHIPS):
				return "too many ships over one planet in the save"
	if not _rows_ok(d.get("rows", []), ROW, ["body", "by", "foe"], known) \
			or not _rows_ok(d.get("falls", []), FALLS, ["ship"], known) \
			or not _rows_ok(d.get("marks", []), MARKS, ["body", "t", "by", "x", "y"], known):
		return BAD
	for r: Dictionary in d.get("rows", []):
		if int(r.by) == int(r.foe) or (r.warn > 0 and r.end > 0 and (r.end < r.warn or r.end - r.warn > ATTACK_MAX)):
			return BAD
	for m: Dictionary in d.get("marks", []):
		if int(m.by) == int(m.foe):
			return BAD
	for f: Dictionary in d.get("falls", []):
		if over.get(int(f.ship), -1) != int(f.body):
			return BAD
	return ""

## The numbers a ship has only since there is orbit. Whole ones: save_system.gd looked before.
static func _ship_ok(r: Dictionary) -> bool:
	if int(r.ph) == Ships.Ph.ORBIT or r.has("hp") or r.has("sh"):
		if r.kind < 0 or r.kind >= Ships.HP_MAX.size() or r.get("hp", 1) < 1 or r.get("hp", 1) > Ships.HP_MAX[int(r.kind)] or r.get("sh", 0) < 0:
			return false
	return r.get("task", 0) >= 0 and r.get("task", 0) < Task.RUN and r.get("foe", -1) >= -1 and r.get("foe", -1) < MAX_PID \
			and r.get("aim", 0) >= 0 and r.get("aim", 0) <= 1 and (not r.has("fled") or (r.fled >= FLED and int(r.fled) % FLED != 0))

## A list of rows with exactly these keys, whole numbers from 0, real players and planets, rising by `by_keys`.
static func _rows_ok(list, keys: Array, by_keys: Array, known: Dictionary) -> bool:
	if typeof(list) != TYPE_ARRAY or list.size() > MAX_ROWS:
		return false
	var last := []
	for r in list:
		if typeof(r) != TYPE_DICTIONARY or r.size() != keys.size():
			return false
		for k: String in keys:
			if not _whole(r.get(k)) or r[k] < 0 and not k in ["x", "y"]:
				return false
			if k in ["by", "foe"] and r[k] >= MAX_PID:
				return false
		if not known.has(int(r.body)):
			return false
		var now := by_keys.map(func(k: String) -> int: return int(r[k]))
		if not last.is_empty() and not last < now:
			return false
		last = now
	return true

static func _whole(v) -> bool:
	return typeof(v) == TYPE_INT or (typeof(v) == TYPE_FLOAT and absf(v) < 9000000000000000 and v == int(v))
