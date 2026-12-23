extends RefCounted
## Small multiplayer fixes after v0.3.0 (lane net-small): a respawned hero's protection in an old save.

const Defs := preload("res://sim/defs.gd")
const Sim := preload("res://sim/sim.gd")
const SaveSystem := preload("res://sim/save_system.gd")
const TL := preload("res://tests/test_letters.gd")

const GUARD := 6                         # hero_health[6]
var _keep: Array = []

func _load(d: Dictionary):
	var q = Sim.new()
	_keep.append(q)
	q.from_dict(JSON.parse_string(JSON.stringify(d)))
	return q

## `s` as a dictionary with both heroes' countdown at g; old = written before the calm time was part of the countdown.
func _with_guard(s, g: int, old: bool) -> Dictionary:
	var d: Dictionary = JSON.parse_string(JSON.stringify(s.to_dict()))
	d.hero_health[GUARD] = g
	d.players[1].hero_health[GUARD] = g
	if old:
		d.erase("colony_weather")
	return d

func test_net_old_respawn_guard(t) -> void:
	var s = TL._duo(t, 4242)
	if s == null:
		return
	_keep.append(s)
	var calm: int = Defs.HERO_RESPAWN_CALM - Defs.HERO_RESPAWN_GUARD
	t.check(s.to_dict().has("colony_weather"), "a new save carries the mark")
	for g in [1, 100, Defs.HERO_RESPAWN_GUARD]:
		var q = _load(_with_guard(s, g, true))
		t.check(q.hero_guard == g + calm and q.players[1].hero.guard == g + calm,
			"old save, %d left: %d and %d, want %d" % [g, q.hero_guard, q.players[1].hero.guard, g + calm])
		t.check(Defs.hero_safe(q.hero_guard) and Defs.hero_safe(q.players[1].hero.guard), "old save, %d left: both safe" % g)
		var hp: int = q.hero_hp
		q.hurt_hero(5, "a test")
		t.check(q.hero_hp == hp, "old save, %d left: no damage" % g)
		var n = _load(_with_guard(s, g, false))
		t.check(n.hero_guard == g and n.players[1].hero.guard == g, "new save, %d left: stays" % g)
		t.check(not Defs.hero_safe(n.hero_guard), "new save, %d left: only the calm time" % g)
		var again = TL._copy(q)
		t.check(again != null and again.hero_guard == g + calm and again.state_hash() == q.state_hash(),
			"saved again, %d left: added once" % g)
	for old in [true, false]:
		for g in [0, Sim.ABOARD_GUARD]:
			var q = _load(_with_guard(s, g, old))
			t.check(q.hero_guard == g and q.players[1].hero.guard == g, "%d stays (old %s)" % [g, old])

## A town of citizens (one player), the cheap one: no steps needed for the checks below.
func _cit_town(sd: int):
	var was: bool = Sim.citizens_new_worlds
	Sim.citizens_new_worlds = true
	var s = Sim.new()
	s.new_game(sd)
	Sim.citizens_new_worlds = was
	_keep.append(s)
	return s

## Lane net-small: the bushes every citizen skips for a while are in the hash, in their order, and only when there
## are any.
func test_net_commons_skip_in_hash(t) -> void:
	var s = _cit_town(4243)
	var h = s.colony.cit_host
	if h == null:
		t.check(false, "setup: citizens")
		return
	var none: int = s.state_hash()
	h.skip_commons(1000, s.tick + 300)
	h.skip_commons(2000, s.tick + 400)
	var both: int = s.state_hash()
	t.check(both != none, "skipped bushes change the hash")
	var q = TL._copy(s)
	_keep.append(q)
	t.check(q != null and q.state_hash() == both, "a joiner has the same hash")
	var d: Dictionary = JSON.parse_string(JSON.stringify(s.to_dict()))
	d.citizens.host.erase("commons_skip")
	t.check(_load(d).state_hash() == none, "a machine without them shows up")
	h._commons_skip.reverse()
	t.check(s.state_hash() != both, "their order counts (the oldest is dropped first)")
	# 64 is the most the list holds: what it adds to one hash.
	h._commons_skip.clear()
	var us := [0, 0]
	for part in 2:
		var u := Time.get_ticks_usec()
		for i in 200:
			hash(h.canonical().slice(1))
		us[part] = Time.get_ticks_usec() - u
		for i in 64:
			h.skip_commons(1000 + i, s.tick + 300)
	print("NETSMALL skip list 64 rows: canonical()+hash %.1f us -> %.1f us" % [us[0] / 200.0, us[1] / 200.0])

## The jobs left open at public buildings are filled oldest first. A save sorts a dictionary's keys, so a joiner filled
## them in another order than the host.
func test_net_open_posts_keep_their_order(t) -> void:
	var s = _cit_town(4244)
	var h = s.colony.cit_host
	if h == null:
		t.check(false, "setup: citizens")
		return
	var none: int = s.state_hash()
	for bid in [30, 7, 100, 21]:
		h.posts[bid] = 1 + bid % 3
	var q = TL._copy(s)
	_keep.append(q)
	t.check(q != null and q.colony.cit_host.posts.keys() == [30, 7, 100, 21], "a joiner has them in the host's order (%s)" % [
		q.colony.cit_host.posts.keys() if q != null else []])
	t.check(q != null and q.colony.cit_host.posts == h.posts, "and the same jobs")
	t.check(s.state_hash() != none and q != null and q.state_hash() == s.state_hash(), "in the hash, the same on both")
	h.posts.erase(30)
	h.posts[30] = 1
	t.check(q != null and q.state_hash() != s.state_hash(), "another order shows up in the hash")
	var d: Dictionary = JSON.parse_string(JSON.stringify(s.to_dict()))
	d.citizens.host["posts"] = {"7": 2, "30": 1}
	t.check(_load(d).colony.cit_host.posts == {7: 2, 30: 1}, "an old save's dictionary still loads")

## The tile a hero was told to dig out: saved, and it decides whether he digs, so it is in the hash of both heroes.
func test_net_dig_in_hash(t) -> void:
	var s = TL._duo(t, 4242)
	if s == null:
		return
	_keep.append(s)
	var none: int = s.state_hash()
	var mate: int = hash(s.player_state(1))
	s.hero_dig = 12345
	var one: int = s.state_hash()
	t.check(one != none, "player 0's dig changes the hash")
	s.players[1].hero.dig = 777
	t.check(s.state_hash() != one and hash(s.player_state(1)) != mate, "player 1's too, also in the per player hash")
	var q = TL._copy(s)
	_keep.append(q)
	t.check(q != null and q.state_hash() == s.state_hash(), "a joiner has the same")
	s.hero_dig = -1
	s.players[1].hero.dig = -1
	t.check(s.state_hash() == none, "no dig: the hash of before")
