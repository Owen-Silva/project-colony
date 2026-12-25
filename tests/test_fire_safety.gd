extends RefCounted
## Lane fire-tame (QA soak S1): Fire safety makes fire rare and contained; before it, fire still spreads.
## Pure sim (no scene). The chance tests call sim/hazards.gd directly over many ticks (its rolls hash
## the tick, so stepping c.tick gives fresh rolls without running the whole sim).

const Defs = preload("res://sim/defs.gd")
const Skies = preload("res://tests/sky.gd")
const Weather = preload("res://sim/weather.gd")
const Sim = preload("res://sim/sim.gd")
const Commands = preload("res://sim/commands.gd")
const Hazards = preload("res://sim/hazards.gd")
const D = Defs.Difficulty

const SEED := 1
const FAR := 1 << 40     # an "unreachable until" tick that never comes (keeps colonists away)
const TRIES := 600

func _sim(diff: int, techs: Array):
	var s = Sim.new()
	s.new_game(SEED)
	s.enqueue(Commands.set_difficulty(0, diff))
	s.step()
	for id in techs:
		_cheat(s, "unlock_tech", [id])
	return s

func _cheat(s, name: String, args: Array = []) -> void:
	s.enqueue(Commands.cheat(s.tick, name, args))
	s.step()

## Top-left of a w x h rect of open ground near home with a 2-tile ring of open ground around it (so no
## other building is within FIRE_SPREAD_GAP), off the hero.
func _area(s, w: int, h: int) -> Vector2i:
	var c = s.colony
	var n: Vector2i = c.home + Vector2i(10, 0)
	var ht: Vector2i = s.hero_tile()
	for r in range(0, 40):
		for dy in range(-r, r + 1):
			for dx in range(-r, r + 1):
				if maxi(absi(dx), absi(dy)) != r:
					continue
				if _clear(s, n.x + dx - 2, n.y + dy - 2, w + 4, h + 4, ht):
					return Vector2i(posmod(n.x + dx, Defs.WORLD_W), n.y + dy)
	return Vector2i(-1, -1)

func _clear(s, x: int, y: int, w: int, h: int, ht: Vector2i) -> bool:
	var c = s.colony
	for oy in h:
		for ox in w:
			var p := Vector2i(posmod(x + ox, Defs.WORLD_W), y + oy)
			if not s.world.passable(p.x, p.y) or c.is_road(p.x, p.y):
				return false
			if Defs.tile_dist(p, c.home) > Defs.COLONY_RADIUS - 2 or Defs.tile_dist(p, ht) <= 3:
				return false
	return true

func _put(t, s, kind: String, x: int, y: int) -> int:
	var id: int = s.colony.next_id
	var e: String = s.placement_error(kind, x, y)
	t.check(e == "", "%s at (%d, %d): %s" % [kind, x, y, e])
	s.enqueue(Commands.place(s.tick, kind, x, y))
	s.step()
	var b = s.colony.building(id)
	t.check(b != null and b.kind == kind, "%s not placed" % kind)
	if b == null:
		return 0
	s.colony.debug_complete(id)
	b.unreach = FAR          # nobody comes to douse: the fire runs its course
	return id

## A row of n touching storages (2 wide each) near home; their ids, west to east.
func _row(t, s, n: int) -> Array:
	var sz: Vector2i = Defs.bdef("storage").size
	var p := _area(s, sz.x * n, sz.y)
	t.check(p.x != -1, "no room for %d storages" % n)
	var ids: Array = []
	if p.x == -1:
		return ids
	for i in n:
		ids.append(_put(t, s, "storage", posmod(p.x + i * sz.x, Defs.WORLD_W), p.y))
	return ids

## Spread tries from `src` (fire about to reach a FIRE_SPREAD_SECONDS boundary) over TRIES ticks;
## how many lit `dst`. dst is put out again after each try.
func _spread_hits(s, src: Dictionary, dst: Dictionary, caught: bool) -> int:
	var c = s.colony
	var d: int = c.difficulty
	var hits := 0
	var t0: int = c.tick
	for i in TRIES:
		c.tick = t0 + i * 30
		src.fire = Defs.FIRE_SPREAD_SECONDS - 1
		if caught:
			src.caught = 1
		else:
			src.erase("caught")
		Hazards._burn(c, src, d, c.tech.unlocked("fire_safety"))
		if int(dst.get("fire", 0)) > 0:
			hits += 1
			Hazards.put_out(dst)
	c.tick = t0
	return hits

func test_fire_safety_cuts_the_spread_chance(t) -> void:
	for diff in [D.CHILL, D.HARD]:
		var s = _sim(diff, ["mining"])
		var c = s.colony
		var ids := _row(t, s, 2)
		if ids.size() < 2:
			return
		var a: Dictionary = c.building(ids[0])
		var b: Dictionary = c.building(ids[1])
		t.check(Hazards.spread_pct(c, a, diff) == int(Defs.FIRE_SPREAD_PCT[diff]), "before the tech: the old spread chance")
		var before := _spread_hits(s, a, b, false)
		var want: int = TRIES * int(Defs.FIRE_SPREAD_PCT[diff]) / 100
		t.check(before > want * 2 / 3 and before < want * 4 / 3, "diff %d before Fire safety: %d of %d spread tries lit the neighbour (want ~%d)" % [diff, before, TRIES, want])
		_cheat(s, "unlock_tech", ["fire_safety"])
		t.check(c.tech.unlocked("fire_safety"), "fire_safety unlocked")
		t.check(Hazards.spread_pct(c, a, diff) == int(Hazards.FIRE_SAFE_SPREAD_PCT[diff]), "after the tech: the lower chance")
		t.check(int(Hazards.FIRE_SAFE_SPREAD_PCT[diff]) * 3 <= int(Defs.FIRE_SPREAD_PCT[diff]), "the tech cuts spread to a third or less")
		var after := _spread_hits(s, a, b, false)
		t.check(after * 3 < before, "diff %d: Fire safety %d vs %d hits before" % [diff, after, before])
		t.check(after > 0, "diff %d: after Fire safety a fire can still spread from where it started (%d)" % [diff, after])
		var on := _spread_hits(s, a, b, true)
		t.check(on == 0, "diff %d: a fire caught from a neighbour jumped on %d times after Fire safety" % [diff, on])
		print("FIRE-SPREAD diff=%d tries=%d before=%d after=%d caught_after=%d" % [diff, TRIES, before, after, on])

func test_fire_before_the_tech_still_chains_along_a_row(t) -> void:
	var s = _sim(D.CHILL, ["mining"])
	var c = s.colony
	var ids := _row(t, s, 4)
	if ids.size() < 4:
		return
	var a: Dictionary = c.building(ids[0])
	var b: Dictionary = c.building(ids[1])
	# Before the tech a caught fire is unmarked and jumps on like any other.
	var lit := 0
	for i in TRIES:
		c.tick += 30
		Hazards.put_out(a)
		a.fire = 1
		b.fire = Defs.FIRE_SPREAD_SECONDS - 1
		Hazards._burn(c, b, D.CHILL, false)
		t.check(not b.has("caught") and not a.has("caught"), "no caught mark before the tech")
		var c2: Dictionary = c.building(ids[2])
		if int(c2.get("fire", 0)) > 0:
			lit += 1
			Hazards.put_out(c2)
	t.check(lit > 0, "before Fire safety a fire that spread never jumped on")

func test_fire_safety_contains_a_fire_to_its_neighbours(t) -> void:
	var s = _sim(D.CHILL, ["mining", "fire_safety"])
	var c = s.colony
	var ids := _row(t, s, 4)
	if ids.size() < 4:
		return
	var a: Dictionary = c.building(ids[0])
	var b: Dictionary = c.building(ids[1])
	var far_lit := 0
	var near_lit := 0
	for i in TRIES:
		for id in ids:
			Hazards.put_out(c.building(id))
		# Two spread tries in a row: the origin's, then (if it caught) its neighbour's.
		c.tick += 30
		a.fire = Defs.FIRE_SPREAD_SECONDS - 1
		Hazards._burn(c, a, D.CHILL, true)
		if int(b.get("fire", 0)) > 0:
			near_lit += 1
			t.check(b.has("caught"), "a fire caught from a neighbour is marked after the tech")
			c.tick += 30
			b.fire = Defs.FIRE_SPREAD_SECONDS - 1
			Hazards._burn(c, b, D.CHILL, true)
		for k in [2, 3]:
			if int(c.building(ids[k]).get("fire", 0)) > 0:
				far_lit += 1
	t.check(near_lit > 0, "the origin never lit its neighbour (%d tries)" % TRIES)
	t.check(far_lit == 0, "after Fire safety the fire jumped past the first neighbour %d times" % far_lit)
	# Put out clears the mark: a later, fresh fire in the same building starts as an origin again.
	Hazards.put_out(b)
	t.check(not b.has("caught") and int(b.get("fire", 0)) == 0, "put_out clears fire and caught")

## Calls tick_second during a storm for n seconds with building `burn` kept alight (or none); lightning fx count.
func _strikes(s, burn, n: int) -> int:
	var c = s.colony
	var keep_id: int = int(burn.id) if burn is Dictionary else -1
	var hits := 0
	for i in n:
		c.tick += 30
		c.storm_now = true
		c.fx.clear()
		if burn is Dictionary:
			burn.fire = 1
		Hazards.tick_second(c, {}, {})
		for e in c.fx:
			if e.k == "lightning":
				hits += 1
		for b in c.buildings:            # put out whatever lightning lit (not the kept fire)
			if int(b.id) != keep_id and int(b.get("fire", 0)) > 0:
				Hazards.put_out(b)
	return hits

func test_fire_safety_lightning_rods(t) -> void:
	Skies.both(func(live): _fire_safety_lightning_rods(t, live))

func _fire_safety_lightning_rods(t, live: bool) -> void:
	var s = _sim(D.HARD, ["mining"])
	var c = s.colony
	var ids := _row(t, s, 3)
	if ids.size() < 3:
		return
	if live:                                          # lightning comes from the storm over the home, not from storm_now
		Skies.storm(s, 1000000)
		s.step()
		t.check(Weather.bolt_pct(c) == 100, "a storm with lightning over the home (%d%%)" % Weather.bolt_pct(c))
	var keep: Dictionary = c.building(ids[0])
	var n := 3000
	var pre_burning := _strikes(s, keep, n)
	Hazards.put_out(keep)
	var pre := _strikes(s, null, n)
	t.check(pre_burning > 0, "before the tech lightning still strikes while a fire burns (%d)" % pre_burning)
	_cheat(s, "unlock_tech", ["fire_safety"])
	var post := _strikes(s, null, n)
	var post_burning := _strikes(s, keep, n)
	Hazards.put_out(keep)
	t.check(post > 0, "after the tech lightning still strikes sometimes (%d in %d storm s)" % [post, n])
	t.check(post * 3 < pre * 2, "the tech lowers the strike rate (%d vs %d)" % [post, pre])
	t.check(post_burning == 0, "after the tech lightning struck %d times while a fire burned" % post_burning)
	print("FIRE-STRIKE hard storm_s=%d pre=%d pre_burning=%d post=%d post_burning=%d" % [n, pre, pre_burning, post, post_burning])
	c.storm_now = false

func test_fire_safety_pre_tech_rates_unchanged(t) -> void:
	var s = _sim(D.CHILL, ["mining"])
	var c = s.colony
	t.check(Hazards.strike_permil(c, D.CHILL) == int(Defs.FIRE_STRIKE_PERMIL[D.CHILL]), "strike before the tech")
	t.check(Hazards.strike_permil(c, D.HARD) == int(Defs.FIRE_STRIKE_PERMIL[D.HARD]), "strike before the tech (hard row)")
	_cheat(s, "unlock_tech", ["fire_safety"])
	t.check(Hazards.strike_permil(c, D.CHILL) == int(Hazards.FIRE_SAFE_STRIKE_PERMIL[D.CHILL]), "strike after the tech")
	t.check(int(Hazards.FIRE_SAFE_STRIKE_PERMIL[D.CHILL]) < int(Defs.FIRE_STRIKE_PERMIL[D.CHILL]), "lower on Chill")
	t.check(int(Hazards.FIRE_SAFE_STRIKE_PERMIL[D.HARD]) < int(Defs.FIRE_STRIKE_PERMIL[D.HARD]), "lower on Hard")
