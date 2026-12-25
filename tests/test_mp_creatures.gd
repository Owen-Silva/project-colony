extends RefCounted
## Lane MP-CREATURES (multiplayer stage 2, net/MP_CONTRACT.md section 7): creatures in a world of two colonies.
## Pure tests, no nodes. Sim objects are untyped on purpose.
##
## 1. a stalker by player 1's hero hunts it (target code -2) and its bite hurts player 1, never player 0;
## 2. an offline hero is never a target and keeps no creature alive; back online it is hunted again;
## 3. player 1's colonists are prey (bite lands on colony 1's colonist);
## 4. player 1's campfires give light (lit, stalkers keep out);
## 5. a run through dusk, night and dawn: creatures spawn by both players, stalkers never spawn inside either safe
##    radius, every target code names a present hero or a real colonist;
## 6. determinism: two identical runs hash equal, and a mid-run save/load hashes equal to the live run;
## 7. no floats in the creatures' save.

const Defs = preload("res://sim/defs.gd")
const Skies = preload("res://tests/sky.gd")
const Sim = preload("res://sim/sim.gd")
const SaveSystem = preload("res://sim/save_system.gd")
const Raids = preload("res://sim/army/raids.gd")   # army H12 (lane army-raids-wire)

const SEED := 424242
const GRAZER := Defs.Creature.GRAZER
const STALKER := Defs.Creature.STALKER
const SUB := Defs.SUB

# --- Helpers ---------------------------------------------------------------------------------------------------------

static func _wrap_dist(a: Vector2i, b: Vector2i) -> int:
	var dx := absi(a.x - b.x)
	dx = mini(dx, Defs.WORLD_W - dx)
	return maxi(dx, absi(a.y - b.y))

## A 2-player world (as test_mp_core._duo), at a difficulty where stalkers spawn and bite. [] on failure.
static func _duo(t, seed: int) -> Array:
	var s = Sim.new()
	s.new_game(seed)
	var p = s.add_player("Sam", "Free Folk", 1)
	if p == null:
		var h: Vector2i = s.players[0].colony.home
		var at: Vector2i = s.find_landing(posmod(h.x + 400, Defs.WORLD_W), h.y)
		p = s.add_player("Sam", "Free Folk", 1, at)
	t.check(p != null and s.players.size() == 2, "no 2-player world")
	if p == null or s.players.size() != 2:
		return []
	for d in range(Defs.STALKER_DMG.size() - 1, -1, -1):
		if int(Defs.STALKER_DMG[d]) > 0 and int(Defs.STALKER_PER_ZONE[d]) > 0:
			s.difficulty = d
			s._set_difficulty(d)      # the colonies too, as the game's own order does (a load evens them out)
			break
	return [s, p]

## Night, and creatures' derived state rebuilt (as at the top of creatures.step).
static func _night(s) -> void:
	s.day_time = Defs.NIGHT_START + 600
	s.creatures.refresh(s)
	s.creatures._scan_players(s)

## A tile ~30 tiles from player 1's home, away from player 0, out of every campfire's light. (-1, -1) if none.
static func _dark_spot(s, p) -> Vector2i:
	var h1: Vector2i = p.colony.home
	for r in [30, 26, 34, 22]:
		for d in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
			var q := Vector2i(posmod(h1.x + d.x * r, Defs.WORLD_W), clampi(h1.y + d.y * r, 2, Defs.WORLD_HEIGHT_CHUNKS * Defs.CHUNK_SIZE - 3))
			if not s.creatures.lit(q) and _wrap_dist(q, s.players[0].colony.home) > Defs.CREATURE_DESPAWN + 40 \
					and _wrap_dist(q, s.hero_tile()) > Defs.CREATURE_DESPAWN + 40:
				return q
	return Vector2i(-1, -1)

static func _put_hero(p, q: Vector2i) -> void:
	p.hero.x = q.x * SUB + SUB / 2
	p.hero.y = q.y * SUB + SUB / 2
	p.hero.prev_x = p.hero.x
	p.hero.prev_y = p.hero.y
	p.hero.down = 0
	p.hero.guard = 0

## A stalker on tile q (no cooldown), with the step caches current.
static func _stalker_at(s, q: Vector2i) -> Dictionary:
	var c: Dictionary = s.creatures.spawn(STALKER, q)
	s.creatures._scan_players(s)
	return c

static func _setup(t) -> Array:
	var r := _duo(t, SEED)
	if r.is_empty():
		return []
	var s = r[0]
	var p = r[1]
	_night(s)
	var q := _dark_spot(s, p)
	t.check(q.x >= 0, "no dark spot by player 1's home")
	if q.x < 0:
		return []
	_put_hero(p, q)
	s.creatures.list.clear()
	_night(s)
	return [s, p, q]

static func _no_floats(v, path: String, bad: Array) -> void:
	match typeof(v):
		TYPE_FLOAT:
			bad.append(path)
		TYPE_DICTIONARY:
			for k in v:
				_no_floats(v[k], "%s.%s" % [path, k], bad)
		TYPE_ARRAY:
			for i in v.size():
				_no_floats(v[i], "%s[%d]" % [path, i], bad)

# --- 1. Player 1's hero is prey --------------------------------------------------------------------------------------

func test_stalker_hunts_player1_hero(t) -> void:
	var r := _setup(t)
	if r.is_empty():
		return
	var s = r[0]
	var p = r[1]
	var q: Vector2i = r[2]
	var cr = s.creatures
	t.check(cr.hero_tg(0) == 0 and cr.hero_tg(1) == -2 and cr.tg_pid(-2) == 1 and cr.tg_pid(0) == 0 \
		and cr.tg_pid(-1) == -1 and cr.tg_pid(7) == -1, "hero target codes")
	var c := _stalker_at(s, q + Vector2i(2, 0))
	cr._retarget(s, c)
	t.check(int(c.tg) == -2, "stalker 2 tiles from player 1's hero targets %d (want -2)" % int(c.tg))
	# Bite: on the hero's own spot, no cooldown.
	c.x = p.hero.x
	c.y = p.hero.y
	c.cd = 0
	c.stun = 0
	var hp1: int = p.hero.hp
	var hp0: int = s.hero_hp
	cr._tick_stalker(s, c, true)
	t.check(p.hero.hp < hp1, "the bite missed player 1's hero (hp %d -> %d)" % [hp1, p.hero.hp])
	t.check(s.hero_hp == hp0 and s.players[0].hero.hp == hp0, "the bite hurt player 0 (hp %d -> %d)" % [hp0, s.hero_hp])
	t.check(s.acting == 0, "acting %d after a bite on player 1" % s.acting)
	t.check(not cr._far(c), "a stalker by player 1's hero counts as far")

# --- 2. Offline heroes ------------------------------------------------------------------------------------------------

func test_offline_hero_ignored(t) -> void:
	var r := _setup(t)
	if r.is_empty():
		return
	var s = r[0]
	var p = r[1]
	var q: Vector2i = r[2]
	var cr = s.creatures
	var c := _stalker_at(s, q + Vector2i(2, 0))
	var g: Dictionary = cr.spawn(GRAZER, q + Vector2i(-2, 0))
	s.set_present(1, false)
	_night(s)
	t.check(not bool(p.present), "set_present(1, false) left player 1 present")
	t.check(not cr._hero_ok(s, 1), "an offline hero is huntable")
	t.check(cr._pres.size() == 1 and cr._pres[0] == 0, "present players with 1 offline: %s" % cr._pres)
	c.tg = -2
	t.check(not cr._target_ok(s, c), "an offline hero stays a valid target")
	cr._retarget(s, c)
	t.check(int(c.tg) != -2, "a stalker picked the offline hero")
	t.check(cr._far(c), "a stalker by an offline hero is kept alive")
	t.check(cr._far(g), "a grazer by an offline player is kept alive")
	# Back online: hunted again, and its home / hero keep creatures.
	s.set_present(1, true)
	_put_hero(p, q)
	_night(s)
	cr._retarget(s, c)
	t.check(int(c.tg) == -2, "back online, player 1's hero is not hunted (tg %d)" % int(c.tg))
	t.check(not cr._far(g), "a grazer by an online player 1 counts as far")

# --- 3. Player 1's colonists ------------------------------------------------------------------------------------------

func test_player1_colonist_is_prey(t) -> void:
	var r := _setup(t)
	if r.is_empty():
		return
	var s = r[0]
	var p = r[1]
	var q: Vector2i = r[2]
	var cr = s.creatures
	t.check(not p.colony.agents.is_empty(), "colony 1 has no colonists")
	if p.colony.agents.is_empty():
		return
	s.set_present(1, false)        # no hero in the way: the colonist is the only prey here
	var a: Dictionary = p.colony.agents[0]
	var spot := q + Vector2i(0, 3)
	a.x = spot.x * SUB + SUB / 2
	a.y = spot.y * SUB + SUB / 2
	a.inside = false
	_night(s)
	t.check(cr._agent_ok(a), "colony 1's colonist is not prey out in the dark (down %s, hp %d, lit %s)" \
		% [a.down, int(a.hp), cr.lit(spot)])
	t.check(cr._agent(s, int(a.id)) == a and cr._acol == p.colony, "_agent did not find colony 1's colonist")
	var c := _stalker_at(s, spot + Vector2i(2, 0))
	cr._retarget(s, c)
	t.check(int(c.tg) == int(a.id), "stalker by colony 1's colonist targets %d (want %d)" % [int(c.tg), int(a.id)])
	c.x = a.x
	c.y = a.y
	c.cd = 0
	c.stun = 0
	var hp: int = a.hp
	cr._tick_stalker(s, c, true)
	t.check(int(a.hp) < hp, "the bite missed colony 1's colonist (hp %d -> %d)" % [hp, int(a.hp)])
	t.check(s.acting == 0, "acting %d after biting colony 1" % s.acting)

# --- 4. Player 1's campfire light -------------------------------------------------------------------------------------

func test_player1_campfire_light(t) -> void:
	var r := _setup(t)
	if r.is_empty():
		return
	var s = r[0]
	var p = r[1]
	var cr = s.creatures
	var col = p.colony
	var fires0: int = col.campfire_tiles().size()
	var spot := Vector2i(-1, -1)
	for b in col.buildings:
		if b.kind == "campfire":
			spot = Vector2i(b.x, b.y)
			b.done = true
			break
	if spot.x < 0:
		var h: Vector2i = col.home
		for dy in range(-6, 7):
			for dx in range(-6, 7):
				if spot.x < 0 and absi(dx) + absi(dy) >= 3 and col.place("campfire", h.x + dx, h.y + dy) > 0:
					spot = Vector2i(h.x + dx, h.y + dy)
		for b in col.buildings:
			if b.kind == "campfire":
				b.done = true
	t.check(spot.x >= 0, "could not put a campfire in colony 1")
	if spot.x < 0:
		return
	_night(s)
	t.check(col.campfire_tiles().size() >= maxi(fires0, 1), "colony 1 has no finished campfire")
	t.check(cr.lit(spot), "colony 1's campfire gives no light")
	t.check(cr.lit(spot + Vector2i(Defs.LIGHT_RADIUS, 0)), "colony 1's campfire light is short")
	# A hero in that light is not prey.
	_put_hero(p, spot + Vector2i(1, 0))
	_night(s)
	t.check(not cr._hero_ok(s, 1), "player 1's hero in its own campfire light is huntable")
	# Stalker spots never land in light or inside either colony's safe radius.
	for i in 40:
		var at: Vector2i = cr._find_spot(s, spot, 22, 34, STALKER)
		if at.x < 0:
			continue
		t.check(not cr.lit(at), "stalker spot %s is lit" % at)
		for pl in s.players:
			t.check(_wrap_dist(at, pl.colony.home) > Defs.SAFE_RADIUS, "stalker spot %s inside player %d's safe radius" % [at, pl.pid])

# --- 5. A night with two colonies -------------------------------------------------------------------------------------

## Runs dusk -> night -> dawn. Player 1 goes offline for the middle third. Returns [hash, stats, save at the half].
func _night_run(t, seed: int, save_at: int):
	var r := _duo(t, seed)
	if r.is_empty():
		return null
	var s = r[0]
	var p = r[1]
	# Army Decision 2: the Sim attaches its raids to creatures, so a new colony is creature-shielded for its first 2
	# days. This night run tests creatures alone (no raid shields), as before the army wiring.
	s.creatures.raids = null
	Skies.clock(s, Defs.NIGHT_START - 600)
	var n: int = Defs.DAY_TICKS - Defs.NIGHT_START + 1800
	var seen := {}
	var st := {"near0": false, "near1": false, "stalkers": 0, "bad_spawn": [], "bad_tg": [], "offline_hurt": 0,
		"save": "", "hash_at_save": 0}
	var hp1 := -1
	for i in n:
		if i == n / 3:
			s.set_present(1, false)
		if i == 2 * n / 3:
			s.set_present(1, true)
		if i == save_at:
			st.save = SaveSystem.to_json(s, 1)
			st.hash_at_save = s.state_hash()
		s.step()
		if not bool(p.present):
			if hp1 >= 0 and int(p.hero.hp) < hp1:
				st.offline_hurt += 1
			hp1 = int(p.hero.hp)
		else:
			hp1 = -1
		var cr = s.creatures
		for c in cr.list:
			var q: Vector2i = cr.tile_of(c)
			if not seen.has(c.id):
				seen[c.id] = true
				if c.k == STALKER:
					st.stalkers += 1
					for pl in s.players:
						if _wrap_dist(q, pl.colony.home) < Defs.SAFE_RADIUS and st.bad_spawn.size() < 5:
							st.bad_spawn.append([c.id, q, pl.pid])
			for pl in s.players:
				if _wrap_dist(q, pl.colony.home) <= Defs.CREATURE_ZONE:
					st["near%d" % pl.pid] = true
			var tg: int = c.tg
			if tg < -2 and st.bad_tg.size() < 5:          # only 2 players: -1 none, 0 / -2 heroes, > 0 colonists
				st.bad_tg.append([c.id, tg])
	return [s.state_hash(), st, s]

var _main := {}      # the SEED run with a save at the half (tests 5, 6, 7 share it)

func _half() -> int:
	return (Defs.DAY_TICKS - Defs.NIGHT_START + 1800) / 2

func _main_run(t):
	var live: bool = Sim.sun_new_worlds      # one run for each sky
	if not _main.has(live):
		_main[live] = _night_run(t, SEED, _half())
	return _main[live]

func test_night_two_colonies(t) -> void:
	Skies.both(func(_live): _night_two_colonies(t))

func _night_two_colonies(t) -> void:
	var a = _main_run(t)
	if a == null:
		return
	var st: Dictionary = a[1]
	t.check(st.near0 and st.near1, "creatures near home 0: %s, near home 1: %s" % [st.near0, st.near1])
	t.check(st.stalkers > 0, "no stalker all night")
	t.check(st.bad_spawn.is_empty(), "stalkers spawned inside a safe radius: %s" % [st.bad_spawn])
	t.check(st.bad_tg.is_empty(), "target codes naming nothing: %s" % [st.bad_tg])
	t.check(st.offline_hurt == 0, "offline player 1's hero was hurt %d times" % st.offline_hurt)
	t.check(a[2].acting == 0, "acting %d after the run" % a[2].acting)
	print("  mp-creatures: %d stalkers over the night, near both homes" % st.stalkers)

# --- 6. Determinism ---------------------------------------------------------------------------------------------------

func test_determinism_and_save_load(t) -> void:
	var n: int = Defs.DAY_TICKS - Defs.NIGHT_START + 1800
	var half: int = _half()
	var a = _main_run(t)
	var b = _night_run(t, SEED, -1)
	if a == null or b == null:
		return
	t.check(a[0] == b[0], "two identical 2-player nights hash differently")
	# Load the half-way save and run the second half: same end state.
	var copy = Sim.new()
	var err = SaveSystem.from_json(String(a[1].save), copy)
	t.check(String(err) == "", "load failed: %s" % [err])
	t.check(copy.state_hash() == int(a[1].hash_at_save), "hash differs right after the load")
	copy.creatures.raids = null   # as in _night_run (the load re-attaches the Sim's raids)
	for i in range(half, n):
		if i == 2 * n / 3:
			copy.set_present(1, true)
		copy.step()
	t.check(copy.state_hash() == a[0], "save/load at half-night: the copy's end hash differs from the live run")

# --- 7. Ints only -----------------------------------------------------------------------------------------------------

func test_creature_save_ints_only(t) -> void:
	var a = _main_run(t)
	if a == null:
		return
	var s = a[2]
	var r := _setup(t)
	var bad: Array = []
	_no_floats(s.creatures.to_dict(), "creatures", bad)
	if not r.is_empty():
		_no_floats(r[0].creatures.to_dict(), "creatures(setup)", bad)
	t.check(bad.is_empty(), "floats in the creatures' save: %s" % [bad.slice(0, 8)])

# --- Army H12 (lane army-raids-wire): creature packs respect the raids shields --------------------------------------

## One 2-player night. mode 0: no raids object (today); 1: raids attached, no shield; 2: raids attached, player 1's
## colony freshly founded (protected = full shield). Returns [hash, stalkers spawned near player 1, near player 0].
func _shield_run(t, seed: int, mode: int):
	var r := _duo(t, seed)
	if r.is_empty():
		return null
	var s = r[0]
	s.creatures.raids = null   # mode 0 = no raids object (the Sim attaches its own since army Decision 2)
	if mode > 0:
		var rd = Raids.new()
		rd.setup(seed, s.difficulty)
		for pl in s.players:
			var h: Vector2i = pl.colony.home
			rd.set_colony(pl.pid, h.x, h.y, 0, 0, int(s.tick) if (mode == 2 and pl.pid == 1) else -10 * Defs.DAY_TICKS, false)
		s.creatures.raids = rd
	Skies.clock(s, Defs.NIGHT_START - 600)
	var n: int = Defs.DAY_TICKS - Defs.NIGHT_START + 1800
	var seen := {}
	var near := [0, 0]
	for i in n:
		s.step()
		for c in s.creatures.list:
			if c.k != STALKER or seen.has(c.id):
				continue
			seen[c.id] = true
			var q: Vector2i = s.creatures.tile_of(c)
			for pl in s.players:
				if _wrap_dist(q, pl.colony.home) <= Defs.CREATURE_ZONE + 40:
					near[pl.pid] += 1
	return [s.state_hash(), near[1], near[0]]

func test_creature_packs_respect_raid_shields(t) -> void:
	Skies.both(func(_live): _creature_packs_respect_raid_shields(t))

func _creature_packs_respect_raid_shields(t) -> void:
	var a = _shield_run(t, SEED, 0)
	var b = _shield_run(t, SEED, 1)
	var c = _shield_run(t, SEED, 2)
	if a == null or b == null or c == null:
		return
	t.check(a[0] == b[0], "raids attached with no shield: creature run hashes differently (%d vs %d)" % [a[0], b[0]])
	t.check(int(a[1]) > 0, "no stalkers near player 1 without a shield: the test proves nothing")
	t.check(int(c[1]) == 0, "player 1 is protected, yet %d stalkers spawned near his colony" % int(c[1]))
	t.check(int(c[2]) > 0, "player 0 (unshielded) still gets night stalkers")
	print("  creature shield: near p1 %d -> %d, near p0 %d" % [int(a[1]), int(c[1]), int(c[2])])
