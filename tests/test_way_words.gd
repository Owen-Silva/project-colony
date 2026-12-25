extends RefCounted
## Lane way-words: the towns of the long space play that followed the advice on the screen and stood still: the
## advice says that an outpost's mine stands empty and why (B1), names a direction to explore in (B2), and never names a
## place on land nobody has seen (B3); no second quarry while the first has room (B5).

const Defs = preload("res://sim/defs.gd")
const Levels = preload("res://sim/levels.gd")
const CP = preload("res://tests/test_crew_post.gd")
const CW = preload("res://tests/test_coal_way.gd")
const SD = preload("res://tests/test_stone_dry.gd")
const TW = preload("res://tests/test_words_1222.gd")
const SH = preload("res://ui/survival_hud.gd")
const RaidWords = preload("res://sim/army/raid_words.gd")
const Sim = preload("res://sim/sim.gd")
const HostColony = preload("res://sim/citizens/host_colony.gd")
const DC = preload("res://sim/citizens/defs_cit.gd")
const R := Defs.Res

# --- Helpers ---

## A town with n crew, food enough, `mill_n` of them at a woodcutter, a quarry with rock and nobody in it, a mason's site
## that waits for stone, and no stone in the public store.
func _crew_town(t, n: int, mill_n: int, site := true) -> Dictionary:
	var cp = CP.new()
	var s = cp._world()
	var c = s.colony
	c.cit.gov.crew_set = true
	c.cit.pub[R.FOOD] = int(c.cit.pub[R.FOOD]) + 1000
	c.cit.gov.food_in = PackedInt32Array([0, 1000, 1000])
	c.tech.unlock_all()
	var crew: Array = cp._crew(s, n)
	t.check(crew.size() == n, "%d crew (%d)" % [n, crew.size()])
	var mill: int = cp._build(s, "woodcutter")
	var quarry: int = cp._build(s, "quarry")
	var mason: int = cp._build(s, "mason", true) if site else 0
	t.check(mill > 0 and quarry > 0 and (mason > 0 or not site), "woodcutter %d, quarry %d, mason %d" % [mill, quarry, mason])
	c.set_workers(quarry, 0)
	c.set_workers(mill, mill_n)
	c.cit.pub[R.STONE] = 0
	c.cit.pub[R.LOGS] = 0
	var h = c.cit_host
	h._need_tick = -1
	t.check(int(c.building(mill).workers) == mill_n and int(c.building(quarry).workers) == 0, "%d at the woodcutter, nobody in the quarry" % mill_n)
	t.check(c.gather_tiles("quarry", int(c.building(quarry).x), int(c.building(quarry).y)) > 0, "the quarry has rock")
	return {"cp": cp, "s": s, "c": c, "h": h, "crew": crew, "mill": mill, "quarry": quarry, "mason": mason}

# --- B1: an outpost's mine without workers ---

const IDLE_MINE := "your outpost's mine has no workers: "

func test_b1_an_outposts_empty_mine_is_said(t) -> void:
	var w := CW._town(t, 500)
	var s = w.s
	var c = w.c
	CW._show(s, c.OUT_R)
	CW._day(t, s)
	var n := CW._note(c)
	var far: Array = CW._coal(c, c.OUT_R).filter(func(d): return int(d.cx) == int(n.get("ox", -1)) and int(d.cy) == int(n.get("oy", -1)))
	t.check(far.size() == 1, "coal seen farther out: %s" % [n])
	if far.is_empty():
		return
	CW._outpost(t, s, far[0])
	var mine := CW._mine(t, c, far[0])
	CW._steps(s, 800)
	CW._end(t, s)
	t.check(int(mine.workers) == 0, "nobody works there")
	t.check(c.way_out(R.COAL) == IDLE_MINE + "put some in it", "said: '%s' %s" % [c.way_out(R.COAL), CW._note(c)])
	t.check(c._way_line(R.COAL) == "Your outpost's mine has no workers: put some in it.", "the line: '%s'" % c._way_line(R.COAL))
	t.check(c.way_out(R.COAL).length() <= 75, "fits")
	var s2 = CW._loaded(s)
	t.check(s2.state_hash() == s.state_hash() and s2.colony.way_out(R.COAL) == c.way_out(R.COAL), "the same after loading")
	c.set_workers(int(mine.id), 1)
	t.check(int(mine.workers) == 1 and not c.way_out(R.COAL).begins_with(IDLE_MINE), "gone with a worker: '%s'" % c.way_out(R.COAL))
	c.set_workers(int(mine.id), 0)
	CW._leave(c, far[0], 0)
	t.check(not c.way_out(R.COAL).begins_with(IDLE_MINE), "nor for a mine with nothing left: '%s'" % c.way_out(R.COAL))

func test_b1_why_the_outposts_quarry_is_empty(t) -> void:
	var d := SD._dry_town(t, 0, true)
	var s = d.s
	var c = d.c
	c.cit.gov.crew_set = true
	var pair := SD._op_town(t, s, SD._far(t, s, true))
	SD._steps(s, SD.HOUR + SD.LOOK)
	var q: Dictionary = pair[1]
	var idle := "your outpost's quarry has no workers: "
	c.cit_host.held.erase(int(q.id))
	c.set_workers(int(q.id), 0)
	c.cit_host.held.erase(int(q.id))
	t.check(int(q.workers) == 0 and int(q.get("dry", 0)) == 0, "rock left, nobody there")
	if c.cit.crew_ids().is_empty():
		t.check(c.rock_way() == idle + "the town has no crew", "no crew: '%s'" % c.rock_way())
	c.cit_host.held[int(q.id)] = 0
	t.check(c.rock_way() == idle + "you set it to 0", "by hand: '%s'" % c.rock_way())
	c.cit_host.held.erase(int(q.id))
	var cp = CP.new()
	var crew: Array = cp._crew(s, 2)
	t.check(crew.size() == 2, "two crew")
	var mill := 0
	for i in 8:                                    # the town had crew of its own: all of them to work
		if Array(c.cit.crew_ids()).any(func(aid): return c.cit_host._free_crew(c.agent(int(aid)))):
			mill = cp._build(s, "woodcutter")
			c.set_workers(mill, Levels.crew_max(c.building(mill)))
	t.check(mill > 0 and not Array(c.cit.crew_ids()).any(func(aid): return c.cit_host._free_crew(c.agent(int(aid)))), "nobody on the crew is free")
	t.check(int(q.workers) == 0, "and nobody at the outpost's quarry")
	t.check(c.rock_way().begins_with(idle + "all crew are busy"), "all at work: '%s'" % c.rock_way())
	t.check(c.rock_way().length() <= 75, "fits: %d" % c.rock_way().length())
	var busy: int = int(c.building(mill).workers)
	c.set_workers(mill, 0)
	t.check(c.cit_host.staff_keep() == 0 and c.rock_way() == idle + "put some in it", "hands to spare: '%s'" % c.rock_way())
	t.check(cp._build(s, "mason", true) > 0, "a site opens")
	c.set_workers(mill, busy - 1)                  # one is free, and half of the crew is kept
	t.check(c.rock_way() == idle + "free crew are kept for building", "kept for the site: '%s'" % c.rock_way())
	t.check(c.rock_way().length() <= 75, "fits: %d" % c.rock_way().length())
	c.set_workers(mill, 0)
	c.set_workers(int(q.id), 1)
	t.check(int(q.workers) == 1 and not c.rock_way().begins_with(idle), "gone with a worker: '%s'" % c.rock_way())

## Lane small-10: the crew is free but nobody on it may work in a mine. The line left that out: it was too long.
func test_b1_an_outposts_empty_mine_says_what_it_needs(t) -> void:
	var was := [Sim.citizens_new_worlds, HostColony.jobs_new_worlds]
	Sim.citizens_new_worlds = true
	HostColony.jobs_new_worlds = true
	var w := CW._town(t, 500)
	Sim.citizens_new_worlds = was[0]
	HostColony.jobs_new_worlds = was[1]
	var s = w.s
	var c = w.c
	CW._show(s, c.OUT_R)
	CW._day(t, s)
	var n := CW._note(c)
	var far: Array = CW._coal(c, c.OUT_R).filter(func(d): return int(d.cx) == int(n.get("ox", -1)) and int(d.cy) == int(n.get("oy", -1)))
	t.check(far.size() == 1 and c.cit_jobs, "coal seen farther out, a town with jobs: %s" % [n])
	if far.is_empty():
		return
	CW._outpost(t, s, far[0])
	var mine := CW._mine(t, c, far[0])
	_no_miners(s)
	t.check(CP.new()._crew(s, 3).size() == 3, "three crew")
	CW._steps(s, 800)
	CW._end(t, s)
	_no_miners(s)
	for b in c.buildings:                          # everybody leaves the other jobs (the mine at home has some)
		if b.done and int(b.id) != int(mine.id) and int(b.get("own", 0)) == 0 and Levels.crew_max(b) > 0:
			c.set_workers(int(b.id), 0)
			c.cit_host.held[int(b.id)] = 0          # and stays away (the next hour would put them back)
	t.check(Array(c.cit.crew_ids()).any(func(aid): return c.cit_host._free_crew(c.agent(int(aid)))), "somebody on the crew is free: %s" % [c.cit.crew_ids()])
	var said: String = c.cit_host.pub_staff_why(int(mine.id))
	t.check(int(mine.workers) == 0 and said.begins_with("Mine needs Gathering 40 or School credentials."), "the panel's reason: '%s'" % said)
	var want := IDLE_MINE + "it needs Gathering 40 or School"
	t.check(c.way_out(R.COAL) == want and want.length() <= 75, "said: '%s'" % c.way_out(R.COAL))
	t.check(c.way_card(R.COAL) == CW._cap(want) + ".", "the card: '%s'" % c.way_card(R.COAL))
	n = CW._note(c)
	n.erase("told")                                # the town's news says it too, and neither the save nor the hash keeps the words
	s.events.clear()
	CW._day(t, s)
	t.check(CW._count(s, CW._cap(want) + ".") == 1, "the news: %s" % CW._said(s))
	t.check(CW._count(s, CW._cap(IDLE_MINE).trim_suffix(": ")) == 1, "the news speaks of the mine: %s" % CW._said(s))
	var saved := JSON.stringify(s.to_dict())
	print("S10 TOWN tick=%d hash=%s saved=%s bytes=%d" % [s.tick, s.state_hash(), saved.sha256_text(), saved.length()])
	t.check(not saved.contains("has no workers") and not saved.contains("it needs Gathering"), "the words are not saved")
	t.check(CW._loaded(s).state_hash() == s.state_hash(), "the same after loading")

## Nobody in town may work in a mine.
func _no_miners(s) -> void:
	var sk = s.colony.cit.sk
	for aid in CP.new()._adults(s):
		sk.set_level(aid, DC.SK_GATHER, 10, s.tick / Defs.DAY_TICKS)
		sk.cred[aid] = 0

# --- B2: a direction to explore in ---

func _dir_said(t, s, r: int, n: Dictionary, what: String, kind: String) -> void:
	var c = s.colony
	var ex = c._explore()
	t.check(n.has("ex") and n.has("ey"), "the edge is kept: %s" % [n])
	var at := Vector2i(int(n.get("ex", 0)), int(n.get("ey", 0)))
	t.check(at.y >= 0 and not ex.is_explored(at.x, at.y), "nobody has seen the land at %s" % at)
	t.check([Vector2i(4, 0), Vector2i(-4, 0), Vector2i(0, 4), Vector2i(0, -4)].any(func(o): return ex.is_explored(at.x + o.x, at.y + o.y)), "and it begins there")
	var want := "explore %s to find %s, then build an outpost and a %s there" % [RaidWords.way([at.x, at.y], [c.home.x, c.home.y]), what, kind]
	t.check(c.way_out(r) == want, "'%s', wanted '%s'" % [c.way_out(r), want])
	t.check(c.way_out(r).length() <= 75, "fits: %d" % c.way_out(r).length())
	var s2 = CW._loaded(s)
	t.check(s2.state_hash() == s.state_hash() and s2.colony.way_out(r) == c.way_out(r), "the same after loading: '%s'" % s2.colony.way_out(r))

func test_b2_explore_names_a_direction_for_coal(t) -> void:
	var w := CW._town(t, 500)
	CW._day(t, w.s)
	_dir_said(t, w.s, R.COAL, CW._note(w.c), "coal", "mine")

func test_b2_explore_names_a_direction_for_rock(t) -> void:
	var d := SD._dry_town(t, 0)
	SD._steps(d.s, SD.HOUR + SD.LOOK)
	SD._next_day(d.s)
	_dir_said(t, d.s, R.STONE, d.c.rock, "rock", "quarry")

## The land the look waits for a way to is seen meanwhile: it goes on to land nobody has seen.
func test_e_land_seen_during_the_look_is_not_named(t) -> void:
	var w := CW._town(t, 500)
	var s = w.s
	var c = w.c
	s.tick = (s.tick / Defs.DAY_TICKS + 1) * Defs.DAY_TICKS - 1
	var l := []
	for i in 9000:
		s.step()
		l = CW._note(c).get("look", [])
		if not l.is_empty() and int(l[0]) == c.WAY_EDGE and int(l[3]) > 2:
			break
	t.check(not l.is_empty() and int(l[0]) == c.WAY_EDGE and int(l[3]) > 2, "it waits for a way: %s" % [l])
	if l.is_empty():
		return
	var p: Vector2i = c._edge_at(int(l[2]))
	c._explore().reveal_disc(s.world, p.x, p.y, 12)
	CW._end(t, s)
	_dir_said(t, s, R.COAL, CW._note(c), "coal", "mine")

# --- B3: no place on land nobody has seen ---

static func _seen(c, dep: Dictionary) -> bool:
	return dep.tiles.any(func(q): return c._explore().is_explored(q.x, q.y))

func test_b3_coal_nobody_has_seen_is_not_named(t) -> void:
	var w := CW._town(t, 300, 250, 1, Defs.Deposit.COAL, false)
	var s = w.s
	var c = w.c
	t.check(not _seen(c, w.free), "the second deposit lies on land nobody has seen")
	CW._day(t, s)
	t.check(not CW._note(c).has("dep"), "no place is kept: %s" % [CW._note(c)])
	t.check(c.way_out(R.COAL) == "explore to find coal near home", "'%s'" % c.way_out(R.COAL))
	t.check(CW._count(s, "Build a mine on the coal") == 0, "nor told: %s" % CW._said(s))
	var s2 = CW._loaded(s)
	t.check(s2.state_hash() == s.state_hash() and s2.colony.way_out(R.COAL) == c.way_out(R.COAL), "the same after loading")
	CW._show(s, Defs.COLONY_RADIUS + 14)
	t.check(_seen(c, w.free), "now he has seen it")
	CW._day(t, s)
	t.check(int(CW._note(c).get("dep", -1)) == int(w.free.id) and c.way_out(R.COAL).begins_with("build a mine on the coal "), "and it is told: '%s'" % c.way_out(R.COAL))

## One corner of coal farther out seen, and a mountain there: a mine could stand on the rest of it, which nobody has seen.
func test_d_a_place_for_a_mine_in_the_dark_is_not_named(t) -> void:
	var w := CW._town(t, 500)
	var c = w.c
	var ex = c._explore()
	var found := false
	for d in CW._coal(c, c.OUT_R):
		if Defs.tile_dist(Vector2i(int(d.cx), int(d.cy)), c.home) <= Defs.COLONY_RADIUS + 20 or _seen(c, d):
			continue
		var q: Vector2i = d.tiles[0] / 4 * 4
		SD._fill(w.s, q.x, q.y, q.x + 3, q.y + 3, Defs.Terrain.MOUNTAIN)
		ex.reveal_disc(w.s.world, q.x + 1, q.y + 1, 1)
		var was: Dictionary = ex.masks.duplicate()
		ex.reveal_disc(w.s.world, int(d.cx), int(d.cy), 12)
		c._reach_memo.clear()
		found = c._way_spot(R.COAL, d, ex).x >= 0
		ex.masks = was
		if found:
			t.check(_seen(c, d), "a corner of it is seen")
			t.check(c._way_spot(R.COAL, d, ex).x < 0, "no place in the dark: %s" % c._way_spot(R.COAL, d, ex))
			break
	t.check(found, "there is such coal")
	CW._day(t, w.s)
	t.check(int(CW._note(c).get("out", -1)) == 0 and c.way_out(R.COAL) == CW._go(c), "'%s' %s" % [c.way_out(R.COAL), CW._note(c)])

func test_b3_the_card_names_only_coal_he_has_seen(t) -> void:
	var w := CW._town(t, 0, 5000, 1, Defs.Deposit.COAL, false)                    # the mine is empty, the coal nobody has seen is plenty: no note at all
	var c = w.c
	t.check(not _seen(c, w.free), "the second deposit lies on land nobody has seen")
	t.check(c.way_card(R.COAL) == "Explore to find coal near home.", "'%s'" % c.way_card(R.COAL))
	CW._show(w.s, Defs.COLONY_RADIUS + 14)
	t.check(c.way_card(R.COAL) == "Build a mine at the coal near home.", "seen: '%s'" % c.way_card(R.COAL))

# --- B4: no stone while there is rock near home: the screen does say what to do (green before the repairs) ---

func test_b4_no_stone_with_rock_near_home_is_told(t) -> void:
	var w := _crew_town(t, 3, 1)
	TW._set_town(w.c, R.STONE, 0)
	TW._set_town(w.c, R.LOGS, 100)
	t.check(SH.short_good(w.c) == R.STONE, "stone is the good to speak of: %d" % SH.short_good(w.c))
	t.check(SH.short_text(w.c, R.STONE) == "No stone. 1 site waits for it. Put workers in the quarry.", "'%s'" % SH.short_text(w.c, R.STONE))

func test_b5_no_second_quarry_while_the_first_has_room(t) -> void:
	var w := _crew_town(t, 3, 1)
	TW._set_town(w.c, R.STONE, 0)
	TW._set_town(w.c, R.LOGS, 100)
	var b = w.c.building(w.quarry)
	b.workers = 1
	t.check(SH.short_text(w.c, R.STONE).ends_with("Put more workers in the quarry."), "one at work, posts open: '%s'" % SH.short_text(w.c, R.STONE))
	b.workers = Levels.crew_max(b)
	t.check(b.workers > 1 and SH.short_text(w.c, R.STONE).contains("Your quarry is too slow: build another one"), "every post taken: '%s'" % SH.short_text(w.c, R.STONE))
