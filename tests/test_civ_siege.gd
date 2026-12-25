extends RefCounted
## Outposts a civ can take, and sieges on Hard (lane war-l5, sim/civs/civ_siege.gd). Worlds come from tests/test_civ_war.gd.

const TW = preload("res://tests/test_civ_war.gd")
const TD = preload("res://tests/test_civ_desk.gd")
const CivWar = preload("res://sim/civs/civ_war.gd")
const CivSiege = preload("res://sim/civs/civ_siege.gd")
const Diplo = preload("res://sim/civs/diplo.gd")
const Defs = preload("res://sim/defs.gd")
const AD = preload("res://sim/army/army_defs.gd")
const Raids = preload("res://sim/army/raids.gd")
const Outp = preload("res://sim/outposts.gd")
const Relations = preload("res://sim/army/relations.gd")
const Pad = preload("res://sim/space/pad.gd")
const Hazards = preload("res://sim/hazards.gd")
const Hud = preload("res://ui/colony_hud.gd")
const ArmyScreen = preload("res://ui/army_screen.gd")
const Sim = preload("res://sim/sim.gd")
const SaveSystem = preload("res://sim/save_system.gd")
const St = CivWar.St
const Aim = CivWar.Aim
const DAY := Defs.DAY_TICKS
const LOGS := int(Defs.Res.LOGS)

static func _hard(s) -> void:
	s.difficulty = Defs.Difficulty.HARD
	s._set_difficulty(Defs.Difficulty.HARD)

## A finished outpost with 30 logs in its store, `off` tiles from the town of `cid`, on its land.
static func _post(s, cid: int, off: int) -> Variant:
	var c = s.civs.life.civ[cid]
	var g = s.world.gen
	for d in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
		var x: int = posmod(c.x + d.x * off, Defs.WORLD_W)
		var y: int = c.y + d.y * off
		if y < 50 or y > Defs.WORLD_H - 50 or (g.gen_ver >= 2 and g.land_label(x, y) != g.land_label(c.x, c.y)):
			continue
		var b: Dictionary = s.colony._new_building("outpost", x, y)
		s.colony._add_building(b)
		b.done = true
		b["ostore"] = {LOGS: 30}
		Outp.on_change(s.colony, b)
		return b
	return null

## [sim, cid, outpost, its middle]: the soldiers were told to take it.
static func _threat(t) -> Array:
	var w := TW._world(t)
	var s = w[0]
	if s == null:
		return [null]
	var b = _post(s, w[1], 40)
	t.check(b != null, "room for an outpost by the town")
	if b == null:
		return [null]
	TW._anger(s, w[1])
	t.check(TW._go(t, s, s.tick + 3 * DAY, w[1], St.MUSTER), "arms (state %d)" % TW._state(s, w[1]))
	if TW._state(s, w[1]) != St.MUSTER:
		return [null]
	return [s, w[1], b, CivSiege._mid(b)]

## The same, with the host at the outpost.
static func _at_it(t) -> Array:
	var w := _threat(t)
	if w[0] == null or not TW._go(t, w[0], w[0].tick + 12 * DAY, w[1], St.HERE):
		t.check(false, "no host at the outpost")
		return [null]
	return w

## n passes of a host of one man who stands at `at` (he is gone again afterwards).
static func _passes(s, r: Dictionary, at: Vector2i, n: int) -> bool:
	var u: int = _host_man(s, int(r.cid), at)
	var out := false
	for i in n:
		if s.civ_war.siege.here(s, s.civ_war, r, at, 10):
			out = true
			break
	s.army.kill(u)
	return out

static func _host_man(s, cid: int, at: Vector2i) -> int:
	return s.army.spawn("militia", AD.Faction.CIV_FIRST + cid, at.x * AD.SUB, at.y * AD.SUB)

static func _soldier(s, at: Vector2i) -> int:
	return s.army.spawn("militia", AD.player_faction(0), at.x * AD.SUB, at.y * AD.SUB)

func test_siege_constants(t) -> void:
	t.check(CivSiege.RAID == Aim.RAID and CivSiege.OUTPOST == Aim.OUTPOST and CivSiege.SIEGE == Aim.SIEGE and CivSiege.RETAKE == Aim.RETAKE, "aims")
	t.check(CivSiege.HERE == St.HERE and CivSiege.PASS_TICKS == CivWar.PASS_TICKS and CivSiege.HOLD_TICKS == 1800, "state, pass, 60 seconds")

func test_siege_aim_outpost(t) -> void:
	var w := _threat(t)
	var s = w[0]
	if s == null:
		return
	var r: Dictionary = s.civ_war.rows[w[1]]
	t.check(int(r.aim) == Aim.OUTPOST and Vector2i(int(r.tx), int(r.ty)) == w[3], "they come for it, on Chill too: %s" % r)
	t.check(TW._news(s, "They come to take your outpost and all that is in its store.") == 1, "and say so")
	t.check(ArmyScreen.host_want(s.civ_war.host_info(w[1])).begins_with("They come to take your outpost"), "the army screen too")
	w[2]["held"] = 9
	s.civ_war.siege.choose(s, s.civ_war, r)
	r.aim = Aim.DEMAND
	s.civ_war.siege.choose(s, s.civ_war, r)
	t.check(int(r.aim) == Aim.DEMAND, "never one that is lost already")
	w[2].erase("held")
	w[2].done = false
	s.civ_war.siege.choose(s, s.civ_war, r)
	t.check(int(r.aim) == Aim.DEMAND, "nor a building site")

func test_siege_far_outpost_is_safe(t) -> void:
	var w := TW._world(t)
	var s = w[0]
	if s == null:
		return
	var r0: int = 0
	for sid in s.civs.sets:
		if int(s.civs.sets[sid].civ) == int(w[1]):
			r0 = maxi(r0, int(s.civs.sets[sid].r))
	var col = s.colony
	var c = s.civs.life.civ[w[1]]
	for far in [false, true]:
		var gap: int = CivSiege.BESIDE + (1 if far else 0)
		t.check((CivSiege._gap(Vector2i(100, 100), Vector2i(100 + 42 + 10 + gap, 100), 52, CivSiege.BESIDE + 1) <= CivSiege.BESIDE) != far, "gap %d" % gap)
	var b: Dictionary = col._new_building("outpost", col.home.x, col.home.y)
	b.done = true
	var near: bool = CivSiege._gap(col.home, Vector2i(c.x, c.y), 42 + r0, CivSiege.BESIDE + 1) <= CivSiege.BESIDE
	col._add_building(b)
	if not near:
		t.check(s.civ_war.siege._outpost_near(s, w[1], col, Vector2i(c.x, c.y)) == null, "one by the home is not in their land")

## The whole trip with real soldiers: 60 seconds, once, and home again.
func test_siege_outpost_taken(t) -> void:
	var w := _at_it(t)
	var s = w[0]
	if s == null:
		return
	var cid: int = w[1]
	var b: Dictionary = w[2]
	var col = s.colony
	var n: int = col.buildings.size()
	var stock := 0
	var from := -1
	s.players[0].away = {"t0": s.tick, "born": 0, "came": 0, "built": 0, "died": {}, "tech": 0}     # (away-fix 8: the book)
	while s.tick % 30 != 0 or not b.has("held"):
		stock = col.stock_total()   # (his people eat while the soldiers stand there: only the last step counts)
		s.step()
		if from < 0 and s.civ_war.siege.has_state():
			from = s.tick
		if TW._state(s, cid) != St.HERE and not b.has("held"):
			break
	t.check(b.has("held") and int(b.held) == cid + 1, "taken (state %d)" % TW._state(s, cid))
	t.check(from > 0 and s.tick - from >= 1800 and s.tick - from <= 1830, "after 60 seconds: %d ticks" % (s.tick - from))
	t.check(TW._news(s, "are taking your outpost") == 1, "the player was told in time")
	t.check(TW._news(s, "took your outpost and the 30 goods in its store") == 1, "the real number, once")
	t.check(int(s.players[0].away.get("posts", 0)) == 1 and int(s.players[0].away.get("goods", 0)) == 30, "the book: %s" % [s.players[0].away])
	t.check(Outp._total(b) == 0 and col.stock_total() == stock and col.buildings.size() == n,
		"the store is empty, the home untouched: %d left, home %d of %d" % [Outp._total(b), col.stock_total(), stock])
	t.check(TW._state(s, cid) == St.LEAVE and not s.civ_war.siege.failed.has(cid * 8), "they leave, and it was no failure")
	t.check(Outp.removal_error(col, b) == Outp.E_HELD, "it cannot be taken down")
	t.check(Outp.claim_tile_error(col, "gatherer", CivSiege._mid(b).x + 5, CivSiege._mid(b).y) != "", "nothing new on its land")
	col.set_workers(int(b.id), 2)
	t.check(int(b.workers) == 0 and Outp._op(col, int(b.id)) == null, "nobody works there, nothing goes in")
	t.check(Hud.held_lines(s, col, b)[0].contains(s.civs.civ_name(cid)), "the panel names them: %s" % [Hud.held_lines(s, col, b)])
	var q = Sim.new()
	t.check(SaveSystem.from_json(SaveSystem.to_json(s, 1), q) == "" and q.state_hash() == s.state_hash(), "saved while they hold it")

func test_siege_hold_rules(t) -> void:
	var w := _threat(t)
	var s = w[0]
	if s == null:
		return
	var cid: int = w[1]
	var at: Vector2i = w[3]
	var r: Dictionary = s.civ_war.rows[cid]
	r.state = St.HERE
	var siege = s.civ_war.siege
	t.check(not _passes(s, r, at + Vector2i(CivSiege.REACH + 1, 0), 3) and siege.posts.is_empty(), "too far away")
	_passes(s, r, at, 30)
	var key: int = int(w[2].id) * 8
	t.check(siege.posts[key] == [cid, 0, 900], "half way: %s" % siege.posts)
	var b := CivWar.new()
	b.bind(s.civs, s.difficulty)
	b.from_dict(JSON.parse_string(JSON.stringify(s.civ_war.to_dict())))
	t.check(b.canonical() == s.civ_war.canonical() and b.siege.posts == siege.posts, "saved half way")
	var u := _soldier(s, at)
	_passes(s, r, at, 1)
	t.check(not siege.posts.has(key), "a soldier of his stops the clock")
	s.army.kill(u)
	t.check(not _passes(s, r, at, 60) and not w[2].has("held"), "from the start again")
	siege.posts.clear()
	s.players[0].present = false
	s.raids.set_presence(0, false, s.tick)
	_passes(s, r, at, 30)
	t.check(siege.posts.get(key, []) == [cid, 0, 900], "away-fix 10: a dropped line stops nothing: %s" % siege.posts)
	s.raids.past_grace(0, s.tick)
	t.check(s.civ_war.siege.here(s, s.civ_war, r, at, 10) and not w[2].has("held"), "offline past the five minutes: they go")
	s.raids.set_presence(0, true, s.tick)
	s.raids.cols[Raids.K_BACK_UNTIL] = -1
	s.players[0].present = true
	siege.posts.clear()
	var was: int = s.raids.cols[Raids.K_PROT_FROM]
	s.raids.cols[Raids.K_PROT_FROM] = s.tick
	t.check(s.civ_war.siege.here(s, s.civ_war, r, at, 10) and not w[2].has("held"), "a new colony is left alone")
	s.raids.cols[Raids.K_PROT_FROM] = was
	t.check(_passes(s, r, at, 61) and w[2].has("held"), "and taken in the end")

## The minute runs while any of them is there, whoever comes first in the list.
func test_siege_any_man(t) -> void:
	var w := _threat(t)
	var s = w[0]
	if s == null:
		return
	var cid: int = w[1]
	var at: Vector2i = w[3]
	var r: Dictionary = s.civ_war.rows[cid]
	r.state = St.HERE
	var A = s.army
	var siege = s.civ_war.siege
	var key: int = int(w[2].id) * 8
	var far := Vector2i(posmod(at.x + CivSiege.REACH + 5, Defs.WORLD_W), at.y)
	var first := _host_man(s, cid, far)
	var u := _host_man(s, cid, at)
	var st: int = A.state[u]
	t.check(first < u and s.civ_war._units(s, r) == PackedInt32Array([first, u]), "two men, the first far off")
	for i in 3:
		siege.here(s, s.civ_war, r, far, 2)
	t.check(siege.posts.get(key) == [cid, 0, 90], "the second holds it: %s" % siege.posts)
	for bad in [AD.St.ROUT, AD.St.DOWNED]:
		A.state[u] = bad
		siege.here(s, s.civ_war, r, far, 1)
		t.check(not siege.posts.has(key), "not when he runs or is down (%d)" % bad)
		A.state[u] = st
		siege.here(s, s.civ_war, r, far, 2)
		t.check(siege.posts.get(key) == [cid, 0, 30], "from the start again: %s" % siege.posts)
	A.kill(u)
	siege.here(s, s.civ_war, r, far, 1)
	t.check(not siege.posts.has(key), "nobody there")

## Who has lost his nerve guards nothing, on either side.
func test_siege_nerve(t) -> void:
	var w := _threat(t)
	var s = w[0]
	if s == null:
		return
	var cid: int = w[1]
	var at: Vector2i = w[3]
	var r: Dictionary = s.civ_war.rows[cid]
	r.state = St.HERE
	var A = s.army
	var siege = s.civ_war.siege
	var key: int = int(w[2].id) * 8
	var u := _soldier(s, at)
	var st: int = A.state[u]
	var nerve: int = A.morale[u]
	for how in ["fit", "runs", "wavers", "down", "fit"]:
		A.state[u] = {"runs": AD.St.ROUT, "down": AD.St.DOWNED}.get(how, st)
		A.morale[u] = AD.WAVER - 1 if how == "wavers" else nerve
		siege.posts.clear()
		_passes(s, r, at, 2)
		t.check(siege.posts.has(key) == (how != "fit"), "their minute, he %s: %s" % [how, siege.posts])
	siege.posts.clear()
	w[2]["held"] = cid + 1
	var foe: int = A.spawn("militia", AD.Faction.CIV_FIRST + cid, at.x * AD.SUB, at.y * AD.SUB)
	for c in [["fit", "fit", 0], ["fit", "runs", 30], ["runs", "runs", 0], ["fit", "wavers", 30], ["wavers", "wavers", 0]]:
		for i in 2:
			A.state[[u, foe][i]] = AD.St.ROUT if c[i] == "runs" else st
			A.morale[[u, foe][i]] = AD.WAVER - 1 if c[i] == "wavers" else nerve
		siege.posts[key] = [cid, 1, 0]
		siege.step(s, s.civ_war)
		t.check(siege.posts[key] == [cid, 1, c[2]], "winning it back, his man %s, theirs %s: %s" % [c[0], c[1], siege.posts])

func test_siege_win_back(t) -> void:
	var w := _threat(t)
	var s = w[0]
	if s == null:
		return
	var cid: int = w[1]
	var at: Vector2i = w[3]
	var r: Dictionary = s.civ_war.rows[cid]
	r.state = St.HERE
	_passes(s, r, at, 61)
	var siege = s.civ_war.siege
	siege.leave(s, r, 0, false)
	r.state = St.REST
	var b: Dictionary = w[2]
	_soldier(s, at)
	for i in 60:
		siege.step(s, s.civ_war)
	t.check(b.has("held") and siege.back_seconds(0, int(b.id)) == 59, "not yet: %d" % siege.back_seconds(0, int(b.id)))
	siege.step(s, s.civ_war)
	t.check(not b.has("held") and siege.posts.is_empty() and TW._news(s, "You won your outpost back") == 1, "60 seconds")
	t.check(Outp._total(b) == 0 and Outp._op(s.colony, int(b.id)) != null, "empty, and his again")
	_passes(s, r, at, 1)
	b["held"] = cid + 1
	siege.posts[int(b.id) * 8] = [cid, 1, 0]
	s.civs.life._collapse(s.civs.life.civ[cid], s.tick)
	siege.step(s, s.civ_war)
	t.check(not b.has("held") and TW._news(s, "has fallen. Your outpost is yours again") == 1, "a fallen civ holds nothing")
	siege.failed[cid * 8] = 1
	siege.on_restart(0)
	t.check(not siege.has_state(), "a restart forgets")

func test_siege_only_hard_tech_and_failed(t) -> void:
	var w := TW._world(t)
	var s = w[0]
	if s == null:
		return
	var cid: int = w[1]
	var siege = s.civ_war.siege
	var c = s.civs.life.civ[cid]
	var tech: int = c.tech
	for hard in [false, true]:
		for tc in [1, 2]:
			for bad in [false, true]:
				s.difficulty = Defs.Difficulty.HARD if hard else Defs.Difficulty.CHILL
				c.tech = tc
				siege.failed = {cid * 8: 1} if bad else {}
				var r := {"cid": cid, "pid": 0, "aim": Aim.DEMAND, "tx": 1, "ty": 1, "ex": 1, "ey": 1, "launch_tick": 0, "arrive_tick": 0}
				siege.choose(s, s.civ_war, r)
				t.check((int(r.aim) == Aim.SIEGE) == (hard and tc >= 2 and bad), "hard %s tech %d failed %s" % [hard, tc, bad])
	c.tech = tech
	siege.failed = {}
	var r2 := {"cid": cid, "pid": 0, "aim": Aim.RAID}
	siege.leave(s, r2, 0, true)
	t.check(siege.failed.is_empty(), "peace or hunger is no failure")
	siege.leave(s, r2, 0, false)
	t.check(siege.failed.has(cid * 8), "going home with nothing is")
	siege.leave(s, r2, 5, false)
	t.check(siege.failed.is_empty(), "and a good haul forgets it")

## Hard: a host goes from building to building; the crate stands; five and home.
func test_siege_breaks_buildings(t) -> void:
	var w := TW._world(t)
	var s = w[0]
	if s == null:
		return
	var cid: int = w[1]
	_hard(s)
	s.civs.life.civ[cid].tech = maxi(2, s.civs.life.civ[cid].tech)
	var col = s.colony
	TW._anger(s, cid)
	t.check(TW._go(t, s, s.tick + 12 * DAY, cid, St.HERE), "the first host comes (state %d)" % TW._state(s, cid))
	t.check(int(s.civ_war.rows[cid].aim) == Aim.RAID, "for goods")
	for u in s.civ_war._units(s, s.civ_war.rows[cid]):
		s.army.kill(u)
	TW._go(t, s, s.tick + 60, cid, St.REST)
	t.check(TW._state(s, cid) == St.REST and s.civ_war.siege.failed.has(cid * 8), "and fails (state %d)" % TW._state(s, cid))
	TW._rich(s, cid)
	for i in 8:
		var h: Dictionary = col._new_building("stone_house", col.home.x + 8 + (i % 4) * 5, col.home.y + 8 + (i / 4) * 5)
		h["lv"] = 4
		col._add_building(h)
		h.done = true
		s.relations.add_bld_damage(0, int(h.id), s._bld_hp(h) - Relations.building_hp("house"))     # as soon down as a house
	TW._anger(s, cid)
	t.check(TW._go(t, s, s.tick + 12 * DAY, cid, St.MUSTER), "arms again (state %d)" % TW._state(s, cid))
	t.check(TW._news(s, "They come to break your walls and buildings.") == 1, "the warning says so")
	t.check(TW._go(t, s, s.tick + 12 * DAY, cid, St.HERE), "comes (state %d)" % TW._state(s, cid))
	if TW._state(s, cid) != St.HERE:
		return
	var n: int = col.buildings.size()
	var crate: int = int(col.buildings[0].id)
	var q = null
	var end: int = s.tick + DAY
	while s.tick < end and TW._state(s, cid) == St.HERE:
		s.step()
		if q != null:
			q.step()
		elif col.buildings.size() == n - 1:
			q = Sim.new()
			t.check(SaveSystem.from_json(SaveSystem.to_json(s, 1), q) == "" and q.state_hash() == s.state_hash(), "saved in the middle")
	t.check(col.buildings.size() == n - CivSiege.SIEGE_FALLS, "%d of %d stand" % [col.buildings.size(), n])
	t.check(q != null and q.state_hash() == s.state_hash(), "and the loaded game went the same way")
	t.check(int(col.buildings[0].id) == crate and TW._news(s, "destroyed your ") == CivSiege.SIEGE_FALLS, "the crate stands, each one told")
	t.check(TW._news(s, "destroyed your apartment block.") == CivSiege.SIEGE_FALLS, "by its name at its own level")
	t.check(TW._state(s, cid) == St.LEAVE and s.civ_war.rows[cid].loot.is_empty(), "no goods with them")
	t.check(not s.civ_war.siege.failed.has(cid * 8), "a siege that worked is no failure")

## A launch pad they break takes the ship on it along: the news says so, by the ship's kind. A pad burns never.
func test_siege_names_the_ship_on_a_pad(t) -> void:
	var w := _at_it(t)
	var s = w[0]
	if s == null:
		return
	s.difficulty = Defs.Difficulty.HARD
	var col = s.colony
	var row: Dictionary = s.civ_war.rows[w[1]]
	for rk in [{"s": 5, "n": 0}, {"s": 5, "n": 0, "k": 1}, {"s": 1, "n": 0, "k": 2}, {"s": 5, "n": 0, "own": 1}, {}]:
		var b: Dictionary = col._new_building(Pad.KIND, col.home.x + 8, col.home.y + 8)
		col._add_building(b)
		b.done = true
		if not rk.is_empty():
			b["rk"] = rk
		t.check(not Hazards.can_burn(b), "a pad never burns")
		var want: String = "destroyed your launch pad%s." % ("" if rk.is_empty() or rk.has("own") else " with the %s on it" % Pad.NAMES[int(rk.get("k", 0))].to_lower())
		var had: int = TW._news(s, want)
		s.civ_war.siege._break(s, s.civ_war, row, CivSiege._mid(b), 1000000)
		t.check(col.building(int(b.id)) == null and TW._news(s, want) == had + 1, "%s: '%s' in %s" % [rk, want, s.events.slice(-3)])

func test_siege_guarded(t) -> void:
	var w := TW._world(t)
	var s = w[0]
	if s == null:
		return
	_hard(s)
	var col = s.colony
	var h: Dictionary = col._new_building("house", col.home.x + 10, col.home.y)
	col._add_building(h)
	h.done = true
	var r := {"cid": w[1], "pid": 0, "aim": Aim.SIEGE, "tx": 0, "ty": 0, "squads": []}
	var at := CivSiege._mid(h)
	var u := _soldier(s, at)
	_passes(s, r, at, 40)
	t.check(col.building(int(h.id)) != null, "defenders beside them stop it (%d)" % u)
	s.difficulty = Defs.Difficulty.CHILL
	t.check(s.civ_war.siege.here(s, s.civ_war, r, at, 10) and col.building(int(h.id)) != null, "never on Chill")
	_hard(s)
	s.army.state[u] = AD.St.ROUT
	_passes(s, r, at, 40)
	t.check(col.building(int(h.id)) == null, "one who runs for his life stops nobody")

## Chill: 60 days of war with a civ that has failed before, and no building is lost.
func test_siege_chill_soak(t) -> void:
	var w := TW._world(t)
	var s = w[0]
	if s == null:
		return
	var cid: int = w[1]
	s.civs.life.civ[cid].tech = maxi(2, s.civs.life.civ[cid].tech)
	var col = s.colony
	var ids: Array = col.buildings.map(func(b): return int(b.id))
	var b = _post(s, cid, 40)
	var end: int = s.tick + 60 * DAY
	var trips := 0
	var was := -1
	while s.tick < end:
		TW._rich(s, cid)
		TW._anger(s, cid)
		if s.civ_war.rows.has(cid):
			s.civ_war.siege.failed[cid * 8] = 1   # (on Hard every host from here on would be a siege)
		TW._go(t, s, mini(end, s.tick + DAY), cid, St.LEAVE)
		var st := TW._state(s, cid)
		if st == St.LEAVE and was != St.LEAVE:
			trips += 1
		was = st
		if st == St.LEAVE:
			s.civ_war._remove(s, s.civ_war.rows[cid])
			TW._go(t, s, s.tick + 60, cid)
	for id in ids:
		t.check(col.building(id) != null, "building %d stands" % id)
	t.check(b == null or (col.building(int(b.id)) != null and TW._news(s, " took your outpost") <= 1), "the outpost is lost once at most")
	t.check(trips >= 2, "%d hosts came" % trips)

## The demand on the desk names what they come for, in the real window.
func scene_test_siege_desk(t) -> void:
	var w := _threat(t)
	var s = w[0]
	if s == null:
		return
	var c := TD._solo(t, s)
	TD._show(t, c, w[1])
	c.tick()
	var said := ""
	for n in c.desk.find_children("*", "Label", true, false):
		if n.is_visible_in_tree():
			said += n.text + "\n"
	t.check(said.contains("They come to take your outpost and all that is in its store."), "the desk says so: %s" % said.substr(0, 400))
	c.host.queue_free()
