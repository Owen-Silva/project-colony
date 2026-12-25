extends RefCounted
## One peace: a pact between two players holds on every planet, and only home's table knows it (relations.gd `lead`).
## Player 0 and Sam (1) both have a town at home and one on the planet `to`; the world is at war.

const Commands = preload("res://sim/commands.gd")
const Defs = preload("res://sim/defs.gd")
const AD = preload("res://sim/army/army_defs.gd")
const Rel = preload("res://sim/army/relations.gd")
const Walls = preload("res://sim/army/walls.gd")
const Rest = preload("res://sim/space/rest.gd")
const PlayersPanel = preload("res://ui/players_panel.gd")
const F = preload("res://tests/test_space_flights.gd")
const Z = preload("res://tests/test_space_rest.gd")
const Apart = preload("res://tests/test_space_apart.gd")
const TP = preload("res://tests/test_pacts.gd")
const UI = preload("res://tests/test_pacts_ui.gd")
const WB = preload("res://tests/test_army_wire_b.gd")
const Desk = preload("res://tests/test_diplo_screen.gd")

## The game around a Diplomacy desk that shows one planet: orders go through the universe.
class DeskHost extends Desk.Host:
	var u = null
	func _enq(c: Dictionary) -> void:
		sent.append(c)
		var x := c.duplicate(true)
		x["by"] = me
		u.enqueue_net(x)
		u.step()

# --- Helpers ---------------------------------------------------------------------------------------------------------

## stay = player 0's hero stands on the planet, else both heroes are at home; sam = Sam has a town there too.
## -> [universe, planet]
static func _two(t, stay := true, sam := true) -> Array:
	var g := Z._away(stay)
	var u = g[0]
	if sam:
		Apart._sam_lands(t, u, g[1])
	Apart._fights(u)
	for id in u.ids:
		var s = u.bodies[id]
		s.relations.pvp_setting = true
		for p in s.players:
			s.relations.cols[p.pid * Rel.K_N + Rel.K_PROT_UNTIL] = 0
	u.step()
	t.check(_foes(u.home) and (not sam or _foes(u.bodies[g[1]])), "setup: war at home %s and there %s" % [_foes(u.home), _foes(u.bodies[g[1]])])
	return g

static func _foes(s) -> bool:
	return WB._hos(s, AD.player_faction(0), AD.player_faction(1)) == 1 and WB._hos(s, AD.player_faction(1), AD.player_faction(0)) == 1

## The order as a screen on planet `body` sends it; it runs on the next tick.
static func _send(u, by: int, to: int, op: String, kind: String, body := 0) -> void:
	var c := Commands.pact(0, to, op, kind)
	c["by"] = by
	if body != 0:
		c["body"] = body
	u.enqueue_net(c)

static func _pact(u, by: int, to: int, op: String, kind: String, body := 0) -> void:
	F._do(u, Commands.pact(0, to, op, kind), by, body)

static func _make(u, kind: String) -> void:
	_pact(u, 0, 1, "offer", kind)
	_pact(u, 1, 0, "accept", kind)

## Neither of them has a town at home any more. A home town never goes without a new one (sim.gd _rel_restart), so this is
## only met in a world begun by new_world, where the first player is a visitor too. Such a world has land_rules, and a load
## without them gives player 0 a fresh colony (sim.gd _load_world, for the first saves of all).
static func _only_there(u) -> void:
	var c = u.home.players[0].colony
	u.home.land_rules = {"x": c.home.x, "y": c.home.y, "cit": c.cit_host != null, "sandbox": false, "instant": false}
	for pid in 2:
		u.home._town_gone(u.home.players[pid], u.home.players[pid].colony)

## What planet `s` answers about the two: [pact, who broke it, offer 0 to 1, offer 1 to 0, ticks left, offer ticks left].
static func _says(s) -> Array:
	var r = s.relations
	return [r.pact_of(0, 1), r.pact_breaker(0, 1), r.offer_of(0, 1), r.offer_of(1, 0), r.pact_left(0, 1, s.tick),
		r.offer_left(0, 1, s.tick), r.offer_left(1, 0, s.tick)]

static func _lines(s, words: String) -> int:
	return s.events.filter(func(e): return String(e).contains(words)).size()

## A soldier of player 0 beside Sam's town there, told to attack Sam's soldier next to him. -> [squad, his, Sam's]
static func _siege(s) -> Array:
	var h: Vector2i = s.players[1].colony.home
	var sq: int = s.army.squads.create(AD.player_faction(0))
	var one: int = s.army.spawn("militia", AD.player_faction(0), h.x * AD.SUB, (h.y + 6) * AD.SUB, sq)
	var foe: int = s.army.spawn("militia", AD.player_faction(1), (h.x + 1) * AD.SUB, (h.y + 6) * AD.SUB)
	s.army.squads.op[sq] = AD.Op.ATTACK
	s.army.squads.otarget[sq] = foe
	return [sq, one, foe]

## The day of notice, or an offer's day, ends `n` ticks from now.
static func _soon(u, field: int, a: int, b: int, n: int) -> void:
	var r = u.home.relations
	if r.pacts.is_empty():
		return
	r.pacts[(a * Rel.PLAYERS + b) * Rel.S_N + field] = u.home.tick + n
	r._pact_derive()

# --- 1 to 4: made, held and broken ------------------------------------------------------------------------------------

func test_one_peace_at_home_stops_a_siege_there(t) -> void:
	var g := _two(t)
	var u = g[0]
	var s = u.bodies[g[1]]
	var x := _siege(s)
	t.check(TP._blow(s, x[1], x[2]), "setup: a blow lands at war")
	_send(u, 0, 1, "offer", "peace")
	u.step()
	t.check(_foes(s) and s.army.squads.op[x[0]] == AD.Op.ATTACK, "an offer stops nobody")
	_send(u, 1, 0, "accept", "peace")
	u.step()
	t.check(u.home.relations.pact_of(0, 1) == Rel.PACT_PEACE and not _foes(u.home), "peace at home")
	t.check(not _foes(s), "and on the other planet in the same tick")
	t.check(s.army.squads.op[x[0]] != AD.Op.ATTACK, "the siege is called off")
	t.check(not TP._blow(s, x[1], x[2]) and not s.relations.can_rob(0, 1, s.tick), "no blow lands and nothing is stolen")
	t.check(s.relations.pact_refusal(s, 0, {"type": "army_order", "op": "attack", "target": x[2]}) != "", "and no new attack is taken")

func test_one_peace_for_towns_on_another_planet_only(t) -> void:
	var g := _two(t)
	var u = g[0]
	var to: int = g[1]
	var s = u.bodies[to]
	_only_there(u)
	u.step()
	t.check(u.home.players[0].colony == null and u.home.players[1].colony == null and _foes(s), "setup: towns there only, at war")
	_pact(u, 0, 1, "offer", "peace", to)
	t.check(_says(s)[2] == Rel.PACT_PEACE, "offered: %s" % [_says(s)])
	Z._steps(u, 3)
	_pact(u, 1, 0, "accept", "peace", to)
	Z._steps(u, 3)
	t.check(_says(s)[0] == Rel.PACT_PEACE and not _foes(s), "accepted, and it holds: %s" % [_says(s)])
	_pact(u, 1, 0, "break", "peace", to)
	t.check(_says(s)[1] == 1 and _says(s)[4] > 0, "broken by Sam, a day's notice: %s" % [_says(s)])
	_soon(u, Rel.S_END, 0, 1, 2)
	Z._steps(u, 3)
	t.check(_says(s)[0] == 0 and _foes(s), "and over: %s" % [_says(s)])
	_make(u, "ally")
	t.check(_says(s)[0] == Rel.PACT_ALLY, "allies: %s" % [_says(s)])
	s._town_gone(s.players[1], s.players[1].colony)
	Z._steps(u, 2)
	t.check(_says(s)[0] == 0 and u.home.relations.pacts.is_empty(), "Sam's last town is gone, and with it the alliance: %s" % [_says(s)])

func test_one_peace_said_once_wherever_they_stand(t) -> void:
	var g := _two(t)
	var u = g[0]
	var to: int = g[1]
	var s = u.bodies[to]
	t.check(u.where(0) == to and u.where(1) == 0, "setup: he is there, Sam is at home")
	u.home.events.clear()
	u.home.event_to.clear()
	s.events.clear()
	s.event_to.clear()
	_pact(u, 0, 1, "offer", "ally", to)
	t.check(_says(u.home)[2] == Rel.PACT_ALLY and _says(u.home) == _says(s), "the offer is at home: %s, %s" % [_says(u.home), _says(s)])
	_pact(u, 1, 0, "accept", "ally")
	Z._steps(u, 2)
	t.check(_says(u.home)[0] == Rel.PACT_ALLY and _says(u.home) == _says(s), "allies on both: %s, %s" % [_says(u.home), _says(s)])
	t.check(_lines(u.home, "are now allies") == 1 and _lines(s, "are now allies") == 0, "told once")
	t.check(_lines(u.home, "offers you an alliance") == 1 and _lines(s, "alliance") == 0, "and the offer too")

func test_one_peace_ends_everywhere_on_the_same_tick(t) -> void:
	var g := _two(t)
	var u = g[0]
	var to: int = g[1]
	var s = u.bodies[to]
	if s.tick == u.home.tick:
		s.tick -= mini(500, s.tick)
	t.check(s.tick != u.home.tick, "setup: the clocks differ: %d and %d" % [s.tick, u.home.tick])
	_make(u, "peace")
	_pact(u, 0, 1, "break", "peace", to)
	t.check(_says(u.home)[4] == Rel.PACT_NOTICE_TICKS and _says(s) == _says(u.home), "a full day on both: %s, %s" % [_says(u.home), _says(s)])
	u.step()
	t.check(not _foes(u.home) and not _foes(s), "it still holds on both")
	_soon(u, Rel.S_END, 0, 1, 4)
	var over := -1
	for i in 8:
		u.step()
		t.check(_foes(u.home) == _foes(s), "tick %d: home %s, there %s" % [i, _foes(u.home), _foes(s)])
		if over < 0 and _foes(s):
			over = i
	t.check(over > 0, "and it did end: %d" % over)
	t.check(_lines(u.home, "peace between") == 1 and _lines(s, "peace between") == 0, "told once")

# --- 5: asleep --------------------------------------------------------------------------------------------------------

func test_one_peace_made_while_it_slept(t) -> void:
	var g := _two(t, false)
	var u = g[0]
	var to: int = g[1]
	var x := _siege(u.bodies[to])
	Rest.put_to_sleep(u, to)
	t.check(u.naps[to].war == [0, 1], "setup: it fell asleep at war: %s" % [u.naps[to].war])
	_make(u, "peace")
	Rest.wake(u, to)
	var s = u.bodies[to]
	var hp := TP._hpq(s.army, x[2])
	t.check(s.army.is_live(x[2]) and s.army.squads.op[x[0]] != AD.Op.ATTACK, "awake: the attack is called off")
	for i in 40:
		u.step()
		if not u.bodies.has(to):
			break
	t.check(not _foes(s) and s.army.is_live(x[2]) and TP._hpq(s.army, x[2]) >= hp, "and no shot falls: %d of %d" % [TP._hpq(s.army, x[2]), hp])
	t.check(Rest.at_war(s) == [], "no war holds it awake: %s" % [Rest.at_war(s)])

## It falls asleep in peace and sleeps on while the peace stands. Only the end of the peace may wake it: a ship that landed
## a moment ago would wake it as well, and then this test says nothing (_nap).
func test_one_peace_over_while_it_slept(t) -> void:
	var g := _two(t, false)
	var u = g[0]
	var to: int = g[1]
	_make(u, "peace")
	u.step()
	_nap(u, to)
	t.check(u.naps[to].war == [], "setup: it fell asleep in peace: %s" % [u.naps[to].war])
	Z._steps(u, 2 * Rest.LOOK + Rest.CALL)
	t.check(u.naps.has(to), "setup: nothing wakes it while the peace stands")
	_pact(u, 1, 0, "break", "peace")
	_soon(u, Rel.S_END, 0, 1, 2)
	var v = Apart._again(t, u, "asleep, the notice running")
	for w in [u, v]:
		var woke := false
		for i in 2 * Rest.LOOK + Rest.CALL + 5:
			w.step()
			woke = woke or w.bodies.has(to)
		t.check(woke, "the war there goes on, as it would have beside him")
	t.check(F._hash(v) == F._hash(u), "the same after a load")

# --- 6 and 7: allies, a ban, a planet asked directly ------------------------------------------------------------------

func test_one_peace_allies_pass_there_too(t) -> void:
	var g := _two(t)
	var u = g[0]
	var s = u.bodies[g[1]]
	_make(u, "ally")
	u.step()
	for pid in 2:
		var bit := 1 << AD.player_faction(1 - pid)
		for w in [u.home, s]:
			t.check(w.relations.pact_mask(pid, Rel.PACT_ALLY) == bit, "gates know the ally of %d" % pid)
			t.check(not w.army.ally_mask.is_empty() and w.army.ally_mask[AD.player_faction(pid)] == bit, "and so do the paths")

func test_one_peace_a_ban_reaches_every_planet(t) -> void:
	var g := _two(t)
	var u = g[0]
	var s = u.bodies[g[1]]
	_pact(u, 0, 1, "offer", "peace", g[1])
	t.check(_says(s)[2] == Rel.PACT_PEACE, "setup: an offer")
	F._do(u, Commands.player_banned(0, 1), -1)
	t.check(_says(u.home)[2] == 0 and _says(s)[2] == 0, "the ban ends it on both: %s, %s" % [_says(u.home), _says(s)])
	t.check(_lines(u.home, "that player is banned") + _lines(s, "that player is banned") == 1, "told once")

func test_one_peace_a_planet_has_no_table(t) -> void:
	var g := _two(t)
	var u = g[0]
	var s = u.bodies[g[1]]
	_make(u, "peace")
	var r: Dictionary = s.relations.pact(0, 1, "break", Rel.PACT_PEACE, s.tick)
	t.check(r.has("err") and _says(s)[1] == -1, "nothing is broken there: %s" % [r])
	t.check(s.relations.pacts.is_empty() and not s.relations.to_dict().has("pacts"), "nothing kept or saved there")

# --- 8 and 9: saves ---------------------------------------------------------------------------------------------------

func test_one_peace_the_same_after_a_load(t) -> void:
	var g := _two(t, false)
	var u = g[0]
	var to: int = g[1]
	for phase in ["offer", "pact", "notice", "asleep", "alone"]:
		match phase:
			"offer": _pact(u, 0, 1, "offer", "peace", to)
			"pact": _pact(u, 1, 0, "accept", "peace")
			"notice": _pact(u, 1, 0, "break", "peace")
			"asleep": Rest.put_to_sleep(u, to)
			"alone":
				if u.naps.has(to):
					Rest.wake(u, to)
				_only_there(u)
				u.step()
				_make(u, "ally")
		var v = Apart._again(t, u, phase)
		t.check(_says(v.home) == _says(u.home), "%s: home says %s, %s" % [phase, _says(v.home), _says(u.home)])
		if u.bodies.has(to):
			t.check(_says(v.bodies[to]) == _says(u.home), "%s: the planet says the same: %s" % [phase, _says(v.bodies[to])])
		Z._steps(v, 5)
		Z._steps(u, 5)
		t.check(F._hash(v) == F._hash(u), "%s: and goes on the same" % phase)
		print("SPACESTAT one_peace %s %s" % [phase, F._hash(u)])      # the same on Windows and Linux (cloud_space_xplat.sh)
	t.check(_says(u.home)[0] == Rel.PACT_ALLY, "the last ones are allies: %s" % [_says(u.home)])

## A planet's own table, as a build before this one kept it.
static func _own(s, rows: Array) -> void:
	var r = s.relations
	r.set("lead", null)
	r.pacts = PackedInt64Array()
	r.pacts.resize(Rel.PAIRS * Rel.S_N)
	for e: Array in rows:
		r.pacts[(e[0] * Rel.PLAYERS + e[1]) * Rel.S_N + e[2]] = e[3]
	r._pact_derive()

func test_one_peace_a_save_with_a_table_on_each_planet(t) -> void:
	for asleep in [false, true]:
		var g := _two(t, false)
		var u = g[0]
		var to: int = g[1]
		var s = u.bodies[to]
		# At home a peace that is running out and an offer; there a firm alliance and an open offer to somebody else.
		_own(u.home, [[0, 1, Rel.S_KIND, 1], [0, 1, Rel.S_END, u.home.tick + 900], [0, 1, Rel.S_BY, 1], [1, 0, Rel.S_OFFER, 1], [1, 0, Rel.S_UNTIL, u.home.tick + 900]])
		_own(s, [[0, 1, Rel.S_KIND, 2], [0, 1, Rel.S_OFFER, 1], [0, 1, Rel.S_UNTIL, s.tick + 900]])
		if asleep:
			Rest.put_to_sleep(u, to)
		var two := Z._reload(u)
		var v = two[1]
		t.check(two[0] == "", "it loads: %s" % two[0])
		var want := [Rel.PACT_ALLY, -1, 0, 0, 0, 0, 0]
		t.check(_says(v.home) == want, "asleep %s: the strongest counts and no offer is left: %s" % [asleep, _says(v.home)])
		if not asleep:
			t.check(_says(v.bodies[to]) == want and v.bodies[to].relations.pacts.is_empty(), "and the planet asks home")
		# Broken now, it stays broken over the next load: an old table counts once.
		_pact(v, 0, 1, "break", "ally")
		_soon(v, Rel.S_END, 0, 1, 1)
		v.step()
		v.step()
		t.check(_says(v.home)[0] == 0, "over: %s" % [_says(v.home)])
		var again = Apart._again(t, v, "loaded once more")
		t.check(_says(again.home)[0] == 0, "and it does not come back: %s" % [_says(again.home)])

# --- 10: what a second reader found (one-peace-2) ---------------------------------------------------------------------

## What the walls and the soldiers of planet `s` know of the pacts and shields. Never saved: a guest builds it from the save.
static func _masks(s) -> Array:
	var out: Array = [Array(s.army.ally_mask)]
	for p in s.players:
		out.append([] if p.colony == null else [p.colony.walls.shield_mask, p.colony.walls.friend_mask, p.colony.walls.shut_mask])
	return out

## Planet `to` falls asleep, and nothing but its war may wake it: Sam's ship landed there a while ago.
static func _nap(u, to: int) -> void:
	for r in u.fleet.rows:
		r.t0 = u.tick - Rest.SOON
	Rest.put_to_sleep(u, to)

## Sam founds a town on the planet while a pact stands and nobody is at war yet: the machine that saw it land and a guest
## who joins now know the same, and his gate lets a soldier of player 0 through on both.
func test_one_peace_a_town_founded_later(t) -> void:
	for kind in ["ally", "peace", "none"]:
		var g := Z._away(true)
		var u = g[0]
		var to: int = g[1]
		Apart._fights(u)
		for id in u.ids:
			u.bodies[id].relations.pvp_setting = true
			u.bodies[id].relations.armed_at = u.bodies[id].tick + Rel.NOTICE_TICKS
		if kind != "none":
			_make(u, kind)
		u.step()
		var s = u.bodies[to]
		Apart._sam_lands(t, u, to)
		t.check(not _foes(s) and s.relations.notice_left(s.tick) > 0, "%s: setup: the day of notice still runs" % kind)
		var c1 = s.players[1].colony
		var at := WB._free_run(s, c1, 2)
		t.check(c1.walls.place(at.x, at.y, Walls.GATE, AD.player_faction(1), 1) == "", "%s: gate piece" % kind)
		s._walls_view()
		Z._steps(u, 2)
		var v = Apart._again(t, u, "%s: a guest joins" % kind)
		Z._steps(u, 1)
		Z._steps(v, 1)
		var w = v.bodies[to]
		t.check(_masks(s) == _masks(w), "%s: the same masks: %s, the guest %s" % [kind, _masks(s), _masks(w)])
		for x in [s, w]:
			var open: bool = not x.players[1].colony.walls.blocks_move(at.x, at.y, AD.player_faction(0))
			t.check(open == (kind == "ally"), "%s: his gate for player 0, %s: open %s" % [kind, "live" if x == s else "the guest", open])
		t.check(F._hash(v) == F._hash(u), "%s: and goes on the same" % kind)
		print("SPACESTAT one_peace founded %s %s %s" % [kind, _masks(s), F._hash(u)])

## Peace made and broken again while the planet slept: the attack given before it does not go on by itself.
func test_one_peace_made_and_over_while_it_slept(t) -> void:
	var g := _two(t, false)
	var u = g[0]
	var to: int = g[1]
	var x := _siege(u.bodies[to])
	_nap(u, to)
	_make(u, "peace")
	_pact(u, 1, 0, "break", "peace")
	_soon(u, Rel.S_END, 0, 1, 2)
	Z._steps(u, 3)
	t.check(u.home.relations.pact_of(0, 1) == 0 and u.naps.has(to), "setup: the peace is over, the planet asleep")
	var v = Apart._again(t, u, "asleep, the peace over")
	for w in [u, v]:
		Rest.wake(w, to)
		var s = w.bodies[to]
		t.check(s.army.is_live(x[2]) and s.army.squads.op[x[0]] != AD.Op.ATTACK, "awake: the old attack is called off")
	Z._steps(u, 3)
	Z._steps(v, 3)
	t.check(F._hash(v) == F._hash(u), "the same after a load")
	print("SPACESTAT one_peace calmed %s" % F._hash(u))

## It fell asleep at war: a peace since then wakes nobody, its end does, and a war with a civ stays.
func test_one_peace_ends_the_war_it_sleeps_with(t) -> void:
	for civ in [false, true]:
		var g := _two(t, false)
		var u = g[0]
		var to: int = g[1]
		if civ:
			Z._quarrel(u, to, true)
		_nap(u, to)
		t.check(u.naps[to].war == [0, 1], "setup: it fell asleep at war: %s" % [u.naps[to].war])
		_make(u, "peace")
		t.check(u.naps[to].war == ([0] if civ else []), "civ %s: whose war is left: %s" % [civ, u.naps[to].war])
		if civ:
			continue
		var v = Apart._again(t, u, "asleep, peace")
		for w in [u, v]:
			var up := false
			for i in 2 * Rest.LOOK + Rest.CALL:
				w.step()
				up = up or w.bodies.has(to)
			t.check(not up, "a war that is over wakes nobody")
		_pact(u, 1, 0, "break", "peace")
		_soon(u, Rel.S_END, 0, 1, 2)
		var woke := false
		for i in 2 * Rest.LOOK + Rest.CALL + 5:
			u.step()
			woke = woke or u.bodies.has(to)
		t.check(woke, "the peace is over: the war there goes on")

## An old save: the planet slept under an alliance only its own table knew. When that ends, the war there goes on.
func test_one_peace_an_old_alliance_asleep(t) -> void:
	var g := _two(t, false)
	var u = g[0]
	var to: int = g[1]
	_own(u.bodies[to], [[0, 1, Rel.S_KIND, 2]])
	_nap(u, to)
	u.naps[to].erase("pact")          # that build knew no such record
	u.naps[to].war = []
	var two := Z._reload(u)
	var v = two[1]
	t.check(two[0] == "" and _says(v.home)[0] == Rel.PACT_ALLY and v.naps.has(to), "it loads, allies at home too: %s" % two[0])
	Z._steps(v, 2 * Rest.LOOK + Rest.CALL)
	t.check(v.naps.has(to), "setup: it sleeps on while they are allies")
	_pact(v, 1, 0, "break", "ally")
	_soon(v, Rel.S_END, 0, 1, 2)
	var w = Apart._again(t, v, "loaded once more")
	for x in [v, w]:
		var woke := false
		for i in 2 * Rest.LOOK + Rest.CALL + 5:
			x.step()
			woke = woke or x.bodies.has(to)
		t.check(woke, "the alliance is over: the war there wakes it")
	t.check(F._hash(v) == F._hash(w), "the same after a load")

## The host switched PvP on while the planet slept: awake, it has what is left of the day of notice, not a day of its own.
func test_one_peace_the_notice_is_homes(t) -> void:
	for left in [0, 700]:
		var g := _two(t, false)
		var u = g[0]
		var to: int = g[1]
		for id in u.ids:
			u.bodies[id].relations.pvp_setting = false
		u.step()
		if u.bodies.has(to):
			_nap(u, to)
		F._do(u, Commands.pvp(0, true), -1)
		var r = u.home.relations
		t.check(r.pvp_on() and r.notice_left(u.home.tick) > 0, "setup: PvP on, %d ticks of notice" % r.notice_left(u.home.tick))
		r.armed_at = u.home.tick + left
		Rest.wake(u, to)
		var s = u.bodies[to]
		t.check(s.relations.notice_left(s.tick) == r.notice_left(u.home.tick), "left %d: there %d, at home %d" % [left, s.relations.notice_left(s.tick), r.notice_left(u.home.tick)])
		u.step()
		t.check(_foes(s) == _foes(u.home), "left %d: war there %s, at home %s" % [left, _foes(s), _foes(u.home)])
		var v = Apart._again(t, u, "awake, the notice left %d" % left)
		Z._steps(u, 3)
		Z._steps(v, 3)
		t.check(F._hash(v) == F._hash(u), "the same after a load")

## Both are protected at home and fight on the planet: its screens say "At war" and offer peace, and the button works.
func scene_test_one_peace_protected_at_home_only(t) -> void:
	var g := _two(t)
	var u = g[0]
	var s = u.bodies[g[1]]
	u.home.relations.cols[1 * Rel.K_N + Rel.K_PROT_UNTIL] = u.home.tick + 5000
	var ps: Array = []
	for me in 2:
		var p = PlayersPanel.new()
		t.root.add_child(p)
		p.open(UI._session(s, me))
		ps.append(p)
	t.check(_foes(s) and UI._line(ps[0], 1) == "At war", "there they fight: '%s'" % UI._line(ps[0], 1))
	t.check(PlayersPanel.pact_view(u.home, 0, 1).get("text") == "At war on another planet", "at home it says where they fight, not only 'Protected': %s" % [PlayersPanel.pact_view(u.home, 0, 1)])
	_press(t, u, ps, 0, "pact_offer_1_1", "Offer peace")
	_press(t, u, ps, 1, "pact_accept_0", "Accept")
	t.check(UI._line(ps[0], 1) == "Peace" and not _foes(s), "peace: '%s'" % UI._line(ps[0], 1))
	s.relations.cols[1 * Rel.K_N + Rel.K_PROT_UNTIL] = s.tick + 5000
	u.home.relations.cols[1 * Rel.K_N + Rel.K_PROT_UNTIL] = 0
	u.home.relations.clear_pacts(1)
	var v: Dictionary = PlayersPanel.pact_view(s, 0, 1)      # protected there, and now they fight at home
	t.check(v.get("text") == "At war on another planet" and (v.buttons as Array).any(func(b): return b[0] == "Offer peace"), "the other way round: %s" % [v])
	u.home.relations.cols[1 * Rel.K_N + Rel.K_PROT_UNTIL] = u.home.tick + 5000
	u.step()
	v = PlayersPanel.pact_view(s, 0, 1)
	t.check(v.get("text") == "Protected" and not (v.buttons as Array).any(func(b): return b[0] == "Offer peace"), "protected on both: %s" % [v])
	for p in ps:
		p.queue_free()

## Protected at home and at war on the planet: the home screen offers the peace as well, and it ends the war there. With no
## fight anywhere there is nothing to end, and only the alliance is offered.
func scene_test_one_peace_offered_at_home_too(t) -> void:
	var g := _two(t)
	var u = g[0]
	var s = u.bodies[g[1]]
	u.home.relations.cols[1 * Rel.K_N + Rel.K_PROT_UNTIL] = u.home.tick + 5000
	u.step()
	var ps: Array = []
	for me in 2:
		var p = PlayersPanel.new()
		t.root.add_child(p)
		p.open(UI._session(u.home, me))
		ps.append(p)
	t.check(_foes(s) and UI._line(ps[0], 1) == "At war on another planet", "at war there %s, at home '%s'" % [_foes(s), UI._line(ps[0], 1)])
	for me in 2:
		t.check(UI._btns(ps[me], 1 - me) == ["Offer peace", "Offer alliance"], "at home player %d is offered %s" % [me, UI._btns(ps[me], 1 - me)])
	var w = Apart._again(t, u, "at war on the planet only")
	t.check(PlayersPanel.pact_view(w.home, 0, 1) == PlayersPanel.pact_view(u.home, 0, 1), "after a load: %s" % [PlayersPanel.pact_view(w.home, 0, 1)])
	_press(t, u, ps, 0, "pact_offer_1_1", "Offer peace")
	_press(t, u, ps, 1, "pact_accept_0", "Accept")
	t.check(UI._line(ps[0], 1) == "Peace" and not _foes(s), "peace: '%s', at war there %s" % [UI._line(ps[0], 1), _foes(s)])
	u.home.relations.clear_pacts(1)
	s.relations.cols[1 * Rel.K_N + Rel.K_PROT_UNTIL] = s.tick + 5000
	u.step()
	for p in ps:
		p.refresh_pacts()
	t.check(UI._line(ps[0], 1) == "Protected" and UI._btns(ps[0], 1) == ["Offer alliance"], "protected on both: '%s' %s" % [UI._line(ps[0], 1), UI._btns(ps[0], 1)])
	for p in ps:
		p.queue_free()

## A banned ally: the alliance still says so and can be broken, on both screens; nothing new can be offered.
func scene_test_one_peace_a_banned_ally_can_be_left(t) -> void:
	for desk in [false, true]:
		var g := _two(t)
		var u = g[0]
		_make(u, "ally")
		F._do(u, Commands.player_banned(0, 1), -1)
		t.check(_says(u.home)[0] == Rel.PACT_ALLY, "setup: the alliance stands")
		if desk:
			Desk.Contract.unbind_net()
			Desk.Contract.me_override = -1
			Desk.PlayersPanel.removed_pids.clear()
			Desk.LettersView.stand_in = null
			var h := DeskHost.new()
			h.u = u
			var a = Desk._client(t, u.home, 0, ["Player 1", "Sam"], h)
			a.session.list[1].banned = true
			a.ui.open_deals(1)
			a.tick()
			t.check(a.text("HeadState") == "Allies" and a.text("Line", a.desk.rows[1]) == "Banned", "the desk: '%s', '%s'" % [a.text("HeadState"), a.text("Line", a.desk.rows[1])])
			t.check(a.text("DeskWhy") == Desk.Desk.T_BANNED, "and why there is no deal: '%s'" % a.text("DeskWhy"))
			t.check(a.desk.pact_box.get_children().map(func(b): return b.text) == ["Break"], "only Break")
			Desk._press(t, a, "Pact_break_%d" % Rel.PACT_ALLY)
			a.desk._head()
			Desk._press(t, a, "Pact_break_%d" % Rel.PACT_ALLY)
			t.check(_says(u.home)[4] > 0 and a.text("HeadState").begins_with("Alliance ends in "), "broken: '%s'" % a.text("HeadState"))
			t.check(a.desk.pact_box.get_child_count() == 0 or not a.desk.pact_part.visible, "and no offer after it")
			_soon(u, Rel.S_END, 0, 1, 1)
			Z._steps(u, 3)
			t.check(a.desk.pact(1).is_empty(), "over: nothing to say: %s" % [a.desk.pact(1)])
			Desk._end([u, a])
			continue
		var f = UI._session(u.home, 0)
		f.list[1].banned = true
		f.list[1].online = false
		var p = PlayersPanel.new()
		t.root.add_child(p)
		p.open(f)
		t.check(UI._line(p, 1) == "Allies" and UI._btns(p, 1) == ["Break"], "the list: '%s', %s" % [UI._line(p, 1), UI._btns(p, 1)])
		_press(t, u, [p], 0, "pact_break_1", "Break")
		_press(t, u, [p], 0, "pact_break_1", "Break it?")
		t.check(_says(u.home)[4] > 0 and UI._line(p, 1).begins_with("Alliance ends in ") and UI._btns(p, 1).is_empty(), "broken: '%s', %s" % [UI._line(p, 1), UI._btns(p, 1)])
		_soon(u, Rel.S_END, 0, 1, 1)
		Z._steps(u, 3)
		p.refresh_pacts()
		t.check(UI._line(p, 1) == "" and UI._btns(p, 1).is_empty(), "over: nothing to say: '%s'" % UI._line(p, 1))
		p.queue_free()

# --- 11: the real buttons ---------------------------------------------------------------------------------------------

func scene_test_one_peace_pressed_on_the_planet(t) -> void:
	for alone in [false, true]:
		var g := _two(t)
		var u = g[0]
		var to: int = g[1]
		var s = u.bodies[to]
		if alone:
			_only_there(u)
			u.step()
		var ps: Array = []
		for me in 2:
			var p = PlayersPanel.new()
			t.root.add_child(p)
			p.open(UI._session(s if me == 0 or alone else u.home, me))
			ps.append(p)
		t.check(UI._line(ps[0], 1) == "At war" and UI._line(ps[1], 0) == "At war", "alone %s: at war: '%s', '%s'" % [alone, UI._line(ps[0], 1), UI._line(ps[1], 0)])
		_press(t, u, ps, 0, "pact_offer_1_1", "Offer peace")
		t.check(_says(u.home)[2] == Rel.PACT_PEACE, "the offer is at home: %s" % [_says(u.home)])
		t.check(UI._line(ps[1], 0) == "At war, offers peace", "Sam reads it: '%s'" % UI._line(ps[1], 0))
		_press(t, u, ps, 1, "pact_accept_0", "Accept")
		t.check(UI._line(ps[0], 1) == "Peace" and UI._line(ps[1], 0) == "Peace", "peace on both: '%s', '%s'" % [UI._line(ps[0], 1), UI._line(ps[1], 0)])
		t.check(not _foes(s), "and no fight there")
		for p in ps:
			p.queue_free()

## The Diplomacy desk of player 0, who stands on a planet where Sam has nothing: it says and does the same as at home.
func scene_test_one_peace_from_the_desk_there(t) -> void:
	var g := _two(t, true, false)
	var u = g[0]
	t.check(u.bodies[g[1]].players[1].colony == null and u.home.players[1].colony != null, "setup: Sam's only town is at home")
	Desk.Contract.unbind_net()
	Desk.Contract.me_override = -1
	Desk.PlayersPanel.removed_pids.clear()
	Desk.LettersView.stand_in = null
	var cs: Array = [u]
	for me in 2:
		var h := DeskHost.new()
		h.u = u
		cs.append(Desk._client(t, u.bodies[g[1]] if me == 0 else u.home, me, ["Player 1", "Sam"], h))
	var a = cs[1]
	var b = cs[2]
	a.ui.open_deals(1)
	b.ui.open_deals(0)
	a.tick()
	b.tick()
	t.check(a.text("HeadState") == "At war" and a.text("Line", a.desk.rows[1]) == "At war", "at war: '%s', '%s'" % [a.text("HeadState"), a.text("Line", a.desk.rows[1])])
	Desk._press(t, a, "Pact_offer_%d" % Rel.PACT_PEACE)
	t.check(_says(u.home)[2] == Rel.PACT_PEACE, "the offer is at home: %s" % [_says(u.home)])
	b.tick()
	Desk._press(t, b, "Pact_accept_%d" % Rel.PACT_PEACE)
	a.tick()
	t.check(u.home.relations.pact_of(0, 1) == Rel.PACT_PEACE and a.text("HeadState") == "Peace" and a.text("Line", a.desk.rows[1]) == "Peace",
		"peace: '%s', '%s'" % [a.text("HeadState"), a.text("Line", a.desk.rows[1])])
	Desk._press(t, a, "Pact_break_%d" % Rel.PACT_PEACE)
	a.desk._head()
	Desk._press(t, a, "Pact_break_%d" % Rel.PACT_PEACE)
	t.check(_says(u.home)[4] > 0 and a.text("HeadState").begins_with("Peace ends in "), "broken from there: '%s'" % a.text("HeadState"))
	Desk._end(cs)

## Hard: Sam's town at home dies while his ship is on its way, and the ship founds one on the other planet. Home still counts
## him as lost for up to a day; the desk at home says what stands between us and ends the war all the same.
func scene_test_one_peace_with_who_lost_his_town_at_home(t) -> void:
	var g := _two(t, false, false)
	var u = g[0]
	var sam = u.home.players[1]
	Apart._hard(u)
	var dies := func() -> void:
		for man in sam.colony.agents.duplicate():
			sam.colony._kill(man, "a test")
		sam.hero.guard = 0
		u.home.hurt_hero(1000, "a test", 1)
		Z._steps(u, 2)
	Apart._sam_lands(t, u, g[1], dies)
	Z._steps(u, 2)
	t.check(sam.defeated and u.population(1, 0) == 0 and u.population(1, g[1]) == 2 and _foes(u.home), "setup: lost at home %s, alive there, at war" % sam.defeated)
	Desk.Contract.unbind_net()
	Desk.Contract.me_override = -1
	Desk.PlayersPanel.removed_pids.clear()
	Desk.LettersView.stand_in = null
	var cs: Array = [u]
	for me in 2:
		var h := DeskHost.new()
		h.u = u
		cs.append(Desk._client(t, u.home, me, ["Player 1", "Sam"], h))
	var a = cs[1]
	var b = cs[2]
	a.ui.open_deals(1)
	b.ui.open_deals(0)
	a.tick()
	b.tick()
	t.check(a.text("HeadState") == "At war" and a.text("Line", a.desk.rows[1]) == "At war", "at war: '%s', '%s'" % [a.text("HeadState"), a.text("Line", a.desk.rows[1])])
	Desk._press(t, a, "Pact_offer_%d" % Rel.PACT_PEACE)
	b.tick()
	Desk._press(t, b, "Pact_accept_%d" % Rel.PACT_PEACE)
	a.tick()
	t.check(sam.defeated and u.home.relations.pact_of(0, 1) == Rel.PACT_PEACE and a.text("HeadState") == "Peace" and a.text("Line", a.desk.rows[1]) == "Peace",
		"peace: '%s', '%s'" % [a.text("HeadState"), a.text("Line", a.desk.rows[1])])
	Desk._end(cs)

## Presses a button as a player can; the order goes out through the session and runs on the next tick.
static func _press(t, u, ps: Array, me: int, key: String, words: String) -> void:
	var b = ps[me].buttons.get(key)
	t.check(b != null, "player %d has the button %s" % [me, key])
	if b == null:
		return
	t.check(b.is_visible_in_tree() and not b.disabled and b.text == words, "%s: '%s'" % [key, b.text])
	u.set_net_out(func(c: Dictionary) -> void:
		var cc := c.duplicate(true)
		cc["by"] = me
		u.enqueue_net(cc))
	b.pressed.emit()
	u.set_net_out(null)
	u.step()
	for p in ps:
		p.refresh_pacts()
