extends RefCounted
## Lane SUN-TESTS: who joins (or loads) a world with the real sun and the weather plays the same world as the host.
## A joining player gets the host's save (net/lockstep.gd _round_trip), so host and loaded copy are compared by hash at
## EVERY tick: loaded at dusk, in the middle of the night, at dawn and in a storm. The world is made the way the game
## makes it (Main.new_sim, the join order); the difficulty is Hard, where nights and storms hurt.
##
## Player 0 has a town with roofs, so people live through the nights and storms that are compared (a storm on Hard kills a
## landing party without a roof within a minute; player 1 has none).
##
## The suite plays one night on one seed. COLONY_SKY_JOIN_LONG=1: 3 nights, 3 seeds, 2,000 ticks after every load, and
## a copy loaded at the first dusk stays to the end; COLONY_SKY_JOIN_LONG=<seed> plays that one alone (minutes each).

const Defs = preload("res://sim/defs.gd")
const Commands = preload("res://sim/commands.gd")
const SaveSystem = preload("res://sim/save_system.gd")
const Lockstep = preload("res://net/lockstep.gd")
const Main = preload("res://game/main.gd")
const Sandbox = preload("res://sim/sandbox.gd")
const Skies = preload("res://tests/sky.gd")
const FirstTurn = preload("res://tests/test_first_turn.gd")

const HARD := 2
const SEEDS := [424242, 7, 31]
const STORM := 2400

func test_join_live_sky(t) -> void:
	Skies.under(true, func(_live): _all(t))

func _all(t) -> void:
	var how := OS.get_environment("COLONY_SKY_JOIN_LONG")
	var long := how != ""
	for seed in (SEEDS if long else SEEDS.slice(0, 1)):
		if not long or how == "1" or how == str(seed):
			_world(t, seed, 3 if long else 1, 2000 if long else 400)

func _world(t, seed: int, nights: int, after: int) -> void:
	var h = Main.new_sim(seed, HARD)
	h.step()
	var join: Dictionary = Commands.player_join(h.tick, 1, "Sam", "Free Folk", 1)
	join["by"] = -1
	h.enqueue(join)
	h.step()
	h.step()
	t.check(h.sun_on and h.weather_on, "seed %d: the live sky is on" % seed)
	t.check(h.players.size() == 2, "seed %d: two players (%d)" % [seed, h.players.size()])
	if h.players.size() != 2:
		return
	Sandbox.setup_new(h, Sandbox.START_TOWN)
	Sandbox.enable(h, false)
	h.colony.instant_build = false
	for p in h.players:
		t.check(int(p.colony.difficulty) == HARD, "seed %d: colony %d is on Hard (%d)" % [seed, p.pid, p.colony.difficulty])
	# the hour at the first home -> what is loaded there (a storm of STORM ticks begins an hour before its load)
	var mid: int = (Defs.NIGHT_START + Defs.DAY_TICKS) / 2
	var points := {Defs.NIGHT_START: "dusk", mid: "the middle of the night", Defs.DAY_TICKS - 300: "dawn", 6000: "a storm"}
	# The hour is read at the place of the first landing: a colony that dies out on Hard may land again elsewhere, and
	# its home's hour jumps with it.
	var x: int = h.players[0].colony.home.x
	var homes := {}
	Skies.clock(h, 5000, x)
	var ends: int = h.tick + nights * Defs.DAY_TICKS - 5000 + 3000
	var copies: Array = []            # [sim, name, last tick to compare]
	var loads := 0
	var storms := 0
	var hurt := 0
	var hp := 0
	var fewest := 1 << 30             # people of player 0 at a load
	var stalked := 0                  # loads with a night stalker about
	while h.tick < ends:
		var hour := Skies.hour(h, x)
		homes[h.colony.home] = [h.colony.pid, h.tick] if not homes.has(h.colony.home) else homes[h.colony.home]
		if hour == 5400:
			Skies.storm(h, STORM)
			for c in copies:
				Skies.storm(c[0], STORM)
		if points.has(hour):
			var what := "seed %d, loaded at %s (tick %d)" % [seed, points[hour], h.tick]
			if hour == 6000:
				t.check(Skies.stormy(h), "%s: there is a storm" % what)
			stalked += int(h.creatures.count(Defs.Creature.STALKER) > 0)
			fewest = mini(fewest, h.players[0].colony.agents.size())
			var l = FirstTurn._load(SaveSystem.to_json(h, 1))
			t.check(l != null, "%s: it loads" % what)
			if l != null:
				t.check(Lockstep.state_hash(l) == Lockstep.state_hash(h), "%s: the same right after the load %s" % [what, FirstTurn._apart(h, l)])
				copies.append([l, what, ends if nights > 1 and loads == 1 else h.tick + after])
				loads += 1
		if h.tick % 3000 == 1500 or h.tick % 3000 == 2100:      # player 1 leaves and comes back, by the host's order
			var gone: bool = h.tick % 3000 == 1500
			for s in [h] + copies.map(func(c): return c[0]):
				var o: Dictionary = Commands.player_offline(s.tick, 1) if gone else Commands.player_online(s.tick, 1)
				o["by"] = -1
				s.enqueue(o)
		h.step()
		storms += int(Skies.stormy(h))
		var now := 0
		for p in h.players:
			now += int(p.hero.hp)
			for a in p.colony.agents:
				now += int(a.hp)
		hurt += int(now < hp)
		hp = now
		var want: int = Lockstep.state_hash(h) if not copies.is_empty() else 0
		for c in copies.duplicate():
			c[0].step()
			if Lockstep.state_hash(c[0]) != want:
				t.check(false, "%s: parted at tick %d (hour %d): %s" % [c[1], h.tick, Skies.hour(h, x), FirstTurn._apart(h, c[0])])
				copies.erase(c)
			elif h.tick >= int(c[2]):
				copies.erase(c)
	t.check(loads == 4 * nights, "seed %d: %d loads" % [seed, loads])
	t.check(copies.is_empty(), "seed %d: every copy was compared to its end (%d open)" % [seed, copies.size()])
	t.check(nights == 1 or stalked > 0, "seed %d: a night stalker is about at a load" % seed)   # (none comes on the first night here)
	t.check(fewest >= 10, "seed %d: people live in the town at every load (%d)" % [seed, fewest])
	t.check(storms >= STORM / 2, "seed %d: it stormed for %d ticks" % [seed, storms])
	print("  [sky join] seed %d: at least %d people at a load, stalkers about at %d loads, %d nights, %d loads, stormy %d ticks, somebody hurt on %d ticks, homes (player, first tick) %s, end hash %d" % [seed, fewest, stalked, nights, loads, storms, hurt, homes, Lockstep.state_hash(h)])
