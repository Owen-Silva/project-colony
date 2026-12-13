extends RefCounted
## Lane v021-sleepvote (Owen 12-12: "your recs for all"): the multiplayer night skip, like Minecraft beds.
## net/MP_CONTRACT.md "Sleep vote". Multiplayer only: single player keeps game/sleep.gd's local fast-forward and never
## sends `sleep_ready`, so its state stays empty there (single-player saves, hashes and ticks are byte-identical).
##
## A player may press Sleep at night when THEIR HERO (not their colonists) is up and within SHELTER_WARM_RADIUS of one
## of THEIR finished shelters. `sleep_ready {on}` (PLAYER) adds or removes the sender. `sim.sleep_ready` = pid -> the
## hero's hp last tick (hurt = it dropped). `sim.sleeping` = every ONLINE, undefeated player is ready (offline colonies
## don't count; a dedicated server plays no colony, so it never counts). While `sim.sleeping`, a lockstep turn steps
## `sim.turn_steps()` = TURN_STEPS ticks instead of `sim.speed`: the same ticks on every machine, just more per turn.
## After every tick (tick()): dawn clears everything; a ready player who went offline, was hurt, went down or left
## their shelter drops out (the world wakes for all; the others stay ready, so the count shows again). A player who
## joins or comes online is not ready, so the world wakes too. Retires when the real moving sun lands (DESIGN.md).

const Defs = preload("res://sim/defs.gd")

const TURN_STEPS := 30           # sim ticks per lockstep turn while the world sleeps (30x 1x speed; 3 min night ~6 s)
const SHELTER_EVERY := 6         # ticks between the hero-by-a-shelter checks of the ready players (O(buildings))

## PLAYER: ready (on) or not.
static func cmd(tick: int, on: bool) -> Dictionary:
	return {"type": "sleep_ready", "tick": tick, "on": on}

## [hp, down] of player pid's hero (the acting player's live values, anyone else's Hero). Read-only.
static func hero_hp_down(sim, pid: int) -> Array:
	if pid == int(sim._acting):
		return [int(sim.hero_hp), int(sim.hero_down)]
	var h = sim.players[pid].hero
	return [int(h.hp), int(h.down)]

## Player pid's hero within SHELTER_WARM_RADIUS of one of its own finished shelters. Read-only (views call it too).
static func near_shelter(sim, pid: int) -> bool:
	var p = sim.player(pid)
	if p == null or p.colony == null:
		return false
	var h: Vector2i = sim.hero_tile_for(pid)
	var c = p.colony
	for b in c.buildings:
		if b.done and c.is_housing_kind(b.kind) and Defs.tile_dist(h, c.center(b)) <= Defs.SHELTER_WARM_RADIUS:
			return true
	return false

## May player pid press Sleep now? Night, online, undefeated, the hero up and by one of its shelters. Read-only.
static func can_sleep(sim, pid: int) -> bool:
	var p = sim.player(pid)
	if p == null or not p.present or p.defeated or not sim.is_night():
		return false
	if int(hero_hp_down(sim, pid)[1]) > 0:
		return false
	return near_shelter(sim, pid)

## [ready, online]: the "Sleeping 1/2" count (online = present and undefeated players). Read-only.
static func counts(sim) -> Array:
	var online := 0
	var ready := 0
	for p in sim.players:
		if p.present and not p.defeated:
			online += 1
			if sim.sleep_ready.has(int(p.pid)):
				ready += 1
	return [ready, online]

## Sim._run "sleep_ready" (acting = the sender).
static func press(sim, pid: int, on: bool) -> void:
	if on:
		if sim.sleep_ready.has(pid) or not can_sleep(sim, pid):
			return
		sim.sleep_ready[pid] = int(hero_hp_down(sim, pid)[0])
	else:
		if not sim.sleep_ready.has(pid):
			return
		sim.sleep_ready.erase(pid)
		_woke(sim, "%s got up." % _name(sim, pid))
	_recount(sim)

## After every tick (Sim.step / _step_multi, acting = player 0). Nothing at all while nobody is ready.
static func tick(sim) -> void:
	if sim.sleep_ready.is_empty():
		return
	if not sim.is_night():
		sim.sleep_ready.clear()
		_woke(sim, "Good morning.")
		sim.sleeping = false
		return
	var shelter: bool = int(sim.tick) % SHELTER_EVERY == 0
	var pids: Array = sim.sleep_ready.keys()
	pids.sort()
	for pid in pids:
		var why := _why_up(sim, int(pid), shelter)
		if why != "":
			sim.sleep_ready.erase(pid)
			_woke(sim, why)
	_recount(sim)

static func _why_up(sim, pid: int, shelter: bool) -> String:
	var p = sim.player(pid)
	if p == null or not p.present:
		return "%s left." % _name(sim, pid)
	if p.defeated:
		return "%s's colony is lost." % _name(sim, pid)
	var hd := hero_hp_down(sim, pid)
	if int(hd[1]) > 0 or int(hd[0]) < int(sim.sleep_ready[pid]):
		return "%s was hurt!" % _name(sim, pid)
	sim.sleep_ready[pid] = int(hd[0])   # healing raises the mark: only a drop counts
	if shelter and not near_shelter(sim, pid):
		return "%s left the shelter." % _name(sim, pid)
	return ""

static func _recount(sim) -> void:
	var was: bool = sim.sleeping
	var c := counts(sim)
	sim.sleeping = int(c[1]) > 0 and int(c[0]) == int(c[1])
	if sim.sleeping and not was:
		sim.sleep_note = ""
	elif was and not sim.sleeping and sim.sleep_note == "":
		sim.sleep_note = "Someone joined."   # a player came online or landed (nobody dropped out)

## The reason the world woke (view only: unsaved, unhashed). Only while it was asleep.
static func _woke(sim, why: String) -> void:
	if sim.sleeping:
		sim.sleep_note = why

static func _name(sim, pid: int) -> String:
	var p = sim.player(pid)
	var n: String = String(p.name) if p != null else ""
	return n if n != "" else "Player %d" % (pid + 1)

## Hash part (only while someone is ready; Sim.state_array and lockstep's "w:clock" slice).
static func canonical(sim) -> Array:
	var pids: Array = sim.sleep_ready.keys()
	pids.sort()
	var a: Array = []
	for pid in pids:
		a.append([int(pid), int(sim.sleep_ready[pid])])
	return ["sleep", a, sim.sleeping]

## Save key "sleep" (only while someone is ready): {"ready": [[pid, hp], ...], "on": bool}.
static func to_save(sim) -> Dictionary:
	return {"ready": canonical(sim)[1], "on": sim.sleeping}

static func from_save(sim, d) -> void:
	sim.sleep_ready = {}
	sim.sleeping = false
	if typeof(d) != TYPE_DICTIONARY:
		return
	for e in d.get("ready", []):
		if typeof(e) == TYPE_ARRAY and e.size() == 2:
			sim.sleep_ready[int(e[0])] = int(e[1])
	sim.sleeping = bool(d.get("on", false)) and not sim.sleep_ready.is_empty()
