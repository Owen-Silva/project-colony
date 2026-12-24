extends RefCounted
## v0.3.1 away 4a: a colony lost on Hard in a shared world (everybody dead and the hero down) lands again one day later at
## a new place, by itself. The old town goes; whoever wiped it out gets nothing; who is away waits; alone nothing changes.

const Sim = preload("res://sim/sim.gd")
const SaveSystem = preload("res://sim/save_system.gd")
const Defs = preload("res://sim/defs.gd")
const Commands = preload("res://sim/commands.gd")
const Contract = preload("res://ui/contract.gd")
const SurvivalHud = preload("res://ui/survival_hud.gd")
const Transport = preload("res://sim/transport/transport.gd")
const Rel = preload("res://sim/army/relations.gd")
const WR = preload("res://tests/test_army_wire_restart.gd")
const Away = preload("res://tests/test_away.gd")
const TB = preload("res://tests/test_bridges.gd")
const Bridges = preload("res://sim/bridges.gd")
const DAY := Defs.DAY_TICKS
const LOST := "The colony is lost: every colonist is dead."

static func _hard(t):
	var w := WR._duo(t, Defs.Difficulty.HARD)
	if w.is_empty():
		return null
	w[0].players[0].name = "Owen"
	w[0].tick += 3 * DAY      # an older world: _soon moves the start of the wait up to a day back, never before the world
	Away._steps(w[0], 31)
	return w[0]

## Everybody dies the way the game kills them, and the hero is knocked out.
static func _lose(s, pid: int) -> void:
	Away._all_die(s.players[pid].colony)
	s.hurt_hero(100000, "a test", pid)
	s.step()

## The day of waiting, cut short: it is over in n ticks.
static func _soon(s, pid: int, n: int) -> void:
	s.players[pid].lost_at = s.tick - DAY + n

func test_fresh_lands_again_after_a_day(t) -> void:
	for pid in 2:                                # 0 = the host's colony (the compat fields), 1 = a guest's
		var s = _hard(t)
		if s == null:
			return
		var what := "player %d" % pid
		var p = s.players[pid]
		var o: int = 1 - pid
		var old = p.colony
		_lose(s, pid)
		t.check(p.defeated and p.lost_at > 0, "%s: lost, at %d" % [what, p.lost_at])
		t.check(bool(s.game_over) == (pid == 0), "%s: the compat field" % what)
		t.check(Away._said(s, LOST + " Your people will land again in one day.", pid) == 1, "%s: he was not told" % what)
		t.check(Away._said(s, "%s lost every colonist. Their people land again in one day." % p.name, o) == 1, "%s: the other was not told" % what)
		Away._steps(s, 60)
		t.check(p.defeated and p.colony == old, "%s: he did not wait" % what)
		_soon(s, pid, 40)
		Away._steps(s, 39)
		t.check(p.defeated and p.colony == old and old.population() == 0, "%s: he landed early" % what)
		Away._steps(s, 32)
		t.check(not p.defeated and p.lost_at == 0 and not s.game_over, "%s: still lost" % what)
		t.check(p.colony != old and p.colony.population() == Defs.START_COLONISTS, "%s: %d people" % [what, p.colony.population()])
		t.check(p.hero.down == 0 and p.hero.hp > 0, "%s: hero down %d, hp %d" % [what, p.hero.down, p.hero.hp])
		t.check(s._acting == 0 and s.colony == s.players[0].colony, "%s: player 0 acts between ticks" % what)
		t.check(s.relations.protected(pid, s.tick), "%s: no protection" % what)
		t.check(Away._said(s, "Your people make a fresh start at a new landing.", pid) == 1, "%s: his words" % what)
		t.check(Away._said(s, "%s has landed again." % p.name, o) == 1, "%s: the other's words" % what)
		t.check(s.players[o].colony.population() > 0, "%s: the other town" % what)

func test_fresh_old_town_is_cleared(t) -> void:
	var s = _hard(t)
	if s == null:
		return
	var p = s.players[1]
	var old = p.colony
	old.stock[Defs.Res.LOGS] += 40
	var tiles: Array = []
	for b in old.buildings:
		for k in old.footprint(b):
			tiles.append(k)
	t.check(not tiles.is_empty() and s.world.blocked.has(tiles[0]), "the old town stands")
	WR._arm(s)
	s.relations.cols[1 * Rel.K_N + Rel.K_KILLER] = 0      # an old fight with player 0: no cut for him now
	_lose(s, 1)
	_soon(s, 1, 10)
	var his: int = s.players[0].colony.stock_total()
	s.players[0].hero.gather = -1
	Away._steps(s, 40)
	t.check(p.colony != old, "a new colony")
	var mine := {}                            # he may land on the same spot again: the new town's own buildings stand there
	for b in p.colony.buildings:
		for k in p.colony.footprint(b):
			mine[k] = true
	for k in tiles:
		t.check(mine.has(k) or not s.world.blocked.has(k), "tile %s is still blocked" % k)
	t.check(old.buildings.is_empty() and s.defences.is_empty(), "the old town is still there")
	t.check(WR._fac_rows(s, 1) == 0 and WR._fac_squads(s, 1) == 0, "its soldiers are still there")
	t.check(Away._said(s, "from the fallen colony", 0) == 0, "player 0 took goods")
	t.check(s.players[0].colony.stock_total() <= his + 10, "player 0 has %d goods, had %d" % [s.players[0].colony.stock_total(), his])

## away-fix 1: the lost town's bridge goes while a man of the other colony stands on it. He is on dry land in that same
## tick: the list of fallen decks is in no save and no hash, so a save (or a joiner) between two ticks must not need it.
func test_fresh_bridge_falls_under_a_friend(t) -> void:
	var s = _hard(t)
	if s == null:
		return
	var p = s.players[1]
	var old = p.colony
	var h: Vector2i = old.home
	TB.paint(s.world, h.x + 16, h.y - 6, h.x + 31, h.y + 6, Defs.Terrain.GRASS)
	TB.paint(s.world, h.x + 22, h.y - 6, h.x + 25, h.y + 6, Defs.Terrain.WATER)
	var id: int = Bridges.place(old, "bridge_wood", h.x + 19, h.y, h.x + 28, h.y)
	t.check(id > 0, "no bridge: " + Bridges.error(old, "bridge_wood", h.x + 19, h.y, h.x + 28, h.y))
	if id <= 0:
		return
	old.debug_complete(id)
	t.check(s.world.is_deck(h.x + 23, h.y), "the deck lies")
	_lose(s, 1)
	_soon(s, 1, 0)
	var ag = s.players[0].colony.agents[0]
	for i in 62:
		if p.colony != old:
			break
		ag.x = Defs.wrap_x(h.x + 23) * Defs.SUB + Defs.SUB / 2
		ag.y = h.y * Defs.SUB + Defs.SUB / 2
		ag.path.clear()
		s.step()
	t.check(p.colony != old and not s.world.is_deck(h.x + 23, h.y), "the old town and its bridge are gone")
	var dx: int = Defs.wrap_dx(int(ag.x) / Defs.SUB, h.x)
	t.check(dx <= 21 or dx >= 26, "he stands in the water, %d tiles east" % dx)
	t.check(s.world.fell.is_empty(), "a fallen deck waits for the next tick, a save would lose it")
	var copy = WR._copy(s)
	t.check(copy.state_hash() == s.state_hash(), "a loaded world is another one")
	Away._steps(s, 30)
	Away._steps(copy, 30)
	t.check(copy.state_hash() == s.state_hash(), "a loaded world went another way")

## A bridge pulled down while the game is paused: whoever stood on it steps off with the order itself. The rescue waited
## for the next step, and the world a friend loads in the pause had lost it: he stood in the water there.
func test_fresh_bridge_pulled_down_in_a_pause(t) -> void:
	var s = _hard(t)
	if s == null:
		return
	var c = s.players[1].colony
	var h: Vector2i = c.home
	TB.paint(s.world, h.x + 16, h.y - 6, h.x + 31, h.y + 6, Defs.Terrain.GRASS)
	TB.paint(s.world, h.x + 22, h.y - 6, h.x + 25, h.y + 6, Defs.Terrain.WATER)
	var id: int = Bridges.place(c, "bridge_wood", h.x + 19, h.y, h.x + 28, h.y)
	t.check(id > 0, "no bridge: " + Bridges.error(c, "bridge_wood", h.x + 19, h.y, h.x + 28, h.y))
	if id <= 0:
		return
	c.debug_complete(id)
	var ag = s.players[0].colony.agents[0]
	ag.x = Defs.wrap_x(h.x + 23) * Defs.SUB + Defs.SUB / 2
	ag.y = h.y * Defs.SUB + Defs.SUB / 2
	ag.path.clear()
	s.paused = true
	var cmd: Dictionary = Commands.deconstruct(s.tick, id)
	cmd["by"] = 1
	s.enqueue_net(cmd)
	s.apply_due()
	t.check(s.paused and not s.world.is_deck(h.x + 23, h.y), "the bridge is still there")
	var copy = WR._copy(s)                                # a friend joins in the pause
	for w in [s, copy]:
		w.paused = false
	Away._steps(s, 1)
	Away._steps(copy, 1)
	for w in [s, copy]:
		var a = w.players[0].colony.agents[0]
		var dx: int = Defs.wrap_dx(int(a.x) / Defs.SUB, h.x)
		t.check(dx <= 21 or dx >= 26, "%s: he stands in the water, %d tiles east" % ["here" if w == s else "the friend's world", dx])
	t.check(copy.state_hash() == s.state_hash(), "the friend's world is another one")
	Away._steps(s, 30)
	Away._steps(copy, 30)
	t.check(copy.state_hash() == s.state_hash(), "it went another way")

func test_fresh_nothing_follows_him(t) -> void:
	var s = _hard(t)
	if s == null:
		return
	s.transport = Transport.new()
	_lose(s, 1)
	Away._steps(s, 30 - s.tick % 30)        # the pass of this tick runs before the ships land (at the end of the tick)
	_soon(s, 1, 0)
	var spot: Vector2i = s.players[0].colony.home
	for pid in 2:
		s.transport.arrivals.append({"id": 900 + pid, "pid": pid, "n": 3, "port": 0, "tile": spot, "t1": s.tick + 100000})
	s.transport._sim_ev.append({"k": "migrants", "pid": 1, "n": 3, "tile": spot})
	s.transport._sim_ev.append({"k": "hero_land", "pid": 1, "tile": spot})
	Away._steps(s, 2)
	var p = s.players[1]
	t.check(not p.defeated, "he landed again")
	t.check(s.transport.arrivals.size() == 1 and int(s.transport.arrivals[0].pid) == 0, "ships at sea: %s" % [s.transport.arrivals])
	t.check(p.colony.population() == Defs.START_COLONISTS, "%d people in the new town" % p.colony.population())
	t.check(Defs.wrap_x(p.hero.x / Defs.SUB) != spot.x, "his hero was moved to the old port")

func test_fresh_people_found_the_town(t) -> void:
	var s = _hard(t)
	if s == null:
		return
	var p = s.players[1]
	var old = p.colony
	_lose(s, 1)
	Away._steps(s, 60)
	old.add_colonists(2)
	Away._steps(s, 31)
	t.check(not p.defeated and p.lost_at == 0 and p.colony == old and old.population() == 2, "newcomers keep the town: %s, %d people" % [p.defeated, old.population()])
	t.check(Away._said(s, "it lives again", 1) == 1, "he was not told")

func test_fresh_saves(t) -> void:
	var s = _hard(t)
	if s == null:
		return
	for p in s.players:
		t.check(not s._player_id(p).has("lost_at"), "a living colony has the field in the save")
	var before: String = JSON.stringify(s.player_state(1))
	t.check(not before.contains("\"lost\""), "and in the hash")
	_lose(s, 1)
	t.check(JSON.stringify(s.player_state(1)).contains("\"lost\""), "the wait is not in the hash")
	_soon(s, 1, 95)
	var mid = WR._copy(s)
	t.check(mid != null and mid.state_hash() == s.state_hash(), "a save in the middle of the wait")
	if mid == null:
		return
	for i in 5:
		Away._steps(s, 30)
		Away._steps(mid, 30)
		t.check(mid.state_hash() == s.state_hash(), "mid wait: pass %d diverged" % i)
	t.check(not s.players[1].defeated, "he landed again")
	var after = WR._copy(s)
	t.check(after != null and after.state_hash() == s.state_hash(), "a save after the landing")
	if after == null:
		return
	for pid in 2:
		t.check(after.relations.protected_left(pid, after.tick) == s.relations.protected_left(pid, s.tick), "protection of %d after a load: %d, was %d" % [
			pid, after.relations.protected_left(pid, after.tick), s.relations.protected_left(pid, s.tick)])
	for i in 4:
		Away._steps(s, 30)
		Away._steps(after, 30)
		t.check(after.state_hash() == s.state_hash(), "after the landing: pass %d diverged" % i)

func test_fresh_old_save_and_host(t) -> void:
	var s = _hard(t)
	if s == null:
		return
	_lose(s, 0)
	s.players[0].lost_at = 0                     # as a save from before v0.3.1 has it
	Away._steps(s, 31)
	t.check(s.players[0].lost_at > s.tick - 32, "the day starts at the load: %d at %d" % [s.players[0].lost_at, s.tick])
	t.check(JSON.stringify(s.state_array()).contains("\"lost0\""), "player 0's wait is not in the hash")
	_soon(s, 0, 40)
	var q = WR._copy(s)
	t.check(q != null and q.players[0].lost_at == s.players[0].lost_at, "player 0's wait is not in the save")
	Away._steps(s, 90)
	if q != null:
		Away._steps(q, 90)
		t.check(q.state_hash() == s.state_hash(), "diverged after a load")
	t.check(not s.players[0].defeated and s.players[0].colony.population() == Defs.START_COLONISTS, "the host landed again")

func test_fresh_absent_player_waits(t) -> void:
	var s = _hard(t)
	if s == null:
		return
	_lose(s, 1)
	Away._host(s, [Commands.player_offline(0, 1)])
	_soon(s, 1, 0)
	Away._steps(s, 90)
	t.check(s.players[1].defeated, "he landed while he was away")
	Away._host(s, [Commands.player_online(0, 1)])
	Away._steps(s, 31)
	t.check(not s.players[1].defeated, "he is back: his people land")

func test_fresh_alone_stays_lost(t) -> void:
	var s = Away._world(Defs.Difficulty.HARD, true)
	Away._all_die(s.colony)
	s.hurt_hero(100000, "a test")
	Away._steps(s, 60)
	t.check(s.game_over and s.players[0].lost_at == 0 and not s._player_id(s.players[0]).has("lost_at"), "alone nothing waits")
	t.check(Away._said(s, LOST, 0) == 1 and Away._said(s, "land again", 0) == 0, "alone the words are as they were")
	t.check(String(s.events[s.events.size() - 1]).length() > 0 and s.events.has(LOST), "exactly as they were")

## away-fix 9: a hosted world with one colony (the first player on a server): the promised day comes true, on a loaded
## copy too. A colony whose player is away waits for him.
func test_fresh_one_colony_on_a_server(t) -> void:
	var s = Away._world(Defs.Difficulty.HARD, true)
	Away._host(s, [Commands.player_names(0, 0, "Owen", "Oak", 0)])
	var p = s.players[0]
	var old = p.colony
	_lose(s, 0)
	t.check(s.game_over and p.lost_at > 0, "lost, at %d" % p.lost_at)
	t.check(Away._said(s, LOST + " Your people will land again in one day.", 0) == 1, "he was not told that they land again")
	t.check(SurvivalHud._lost_text(s).contains("land again in about"), "the card: " + SurvivalHud._lost_text(s))
	s.tick += DAY                                # (the wait cut short: no world is younger than its own start)
	p.lost_at = s.tick - DAY + 40
	Away._host(s, [Commands.player_offline(0, 0)])
	Away._steps(s, 90)
	t.check(p.defeated and p.colony == old, "he landed while he was away")
	Away._host(s, [Commands.player_online(0, 0)])
	var q = Sim.new()
	t.check(SaveSystem.from_json(SaveSystem.to_json(s, 1), q) == "" and q.state_hash() == s.state_hash(), "it loads as it was")
	Away._steps(s, 31)
	Away._steps(q, 31)
	t.check(not p.defeated and p.lost_at == 0 and not s.game_over, "still lost after the promised day")
	var people := int(Away.DC.party(Defs.Difficulty.HARD)["people"])   # (a citizens world: its own landing party)
	t.check(p.colony != old and s.colony == p.colony, "it is not a new town")
	t.check(p.colony.population() == people, "%d people, not %d" % [p.colony.population(), people])
	t.check(s.hero == p.hero and p.hero.down == 0 and s.hero_down == 0 and s.hero_hp > 0, "his hero: down %d, hp %d" % [s.hero_down, s.hero_hp])
	t.check(q.state_hash() == s.state_hash(), "a loaded copy went another way")
	Away._steps(s, 120)
	Away._steps(q, 120)
	t.check(q.state_hash() == s.state_hash() and p.colony.population() > 0, "and it goes on the same")

func scene_test_fresh_card(t) -> void:
	var s = _hard(t)
	if s == null:
		return
	_lose(s, 1)
	_soon(s, 1, 4 * 60 * Defs.TICK_RATE)
	Contract.me_override = 1
	var hud = SurvivalHud.new()
	t.root.add_child(hud)
	hud.refresh(s)
	t.check(hud.game_over_panel.visible, "the card is up")
	t.check(hud.game_over_text.text == "Every colonist died. Your people land again in about 4 minutes.\nStay in the world.", "it says: " + hud.game_over_text.text)
	t.check(not hud.game_over_load.is_visible_in_tree() and not hud.game_over_guest.is_visible_in_tree(), "no save to load in a shared world")
	t.check(hud.game_over_title.is_visible_in_tree(), "Back to title is there")
	_soon(s, 1, 30 * Defs.TICK_RATE)
	hud.refresh(s)
	t.check(hud.game_over_text.text.contains("about 1 minute."), "it counts down: " + hud.game_over_text.text)
	_soon(s, 1, 0)
	Away._steps(s, 31)
	hud.refresh(s)
	t.check(not hud.game_over_panel.visible, "his people landed: the card goes")
	Contract.me_override = -1
	t.root.remove_child(hud)
	hud.queue_free()
