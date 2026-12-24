extends RefCounted
## Lane cross-fix: small faults between the joined pieces of v0.3.2, one test (or two) per fault. Each is red with its
## repair taken out: tools/qa/cloud_cross_reds.sh.

const Defs = preload("res://sim/defs.gd")
const DC = preload("res://sim/citizens/defs_cit.gd")
const Commands = preload("res://sim/commands.gd")
const Session = preload("res://net/session.gd")
const Lines = preload("res://sim/transport/lines.gd")
const DT = preload("res://sim/transport/defs_transport.gd")
const LinesPanel = preload("res://ui/transport/lines_panel.gd")
const ColonyHud = preload("res://ui/colony_hud.gd")
const Overview = preload("res://ui/overview.gd")
const GovScreen = preload("res://ui/gov_screen.gd")
const GameTheme = preload("res://ui/game_theme.gd")
const CW = preload("res://tests/test_crew_wage.gd")
const CrewT = preload("res://tests/test_crew_refill.gd")
const F2 = preload("res://tests/test_simfix2.gd")
const FL = preload("res://tests/test_farm_levels.gd")
const T := Defs.Terrain
const STONE := Defs.Res.STONE

# --- the crew takes a public job left open (host_colony._take_post) ---

## A signed town with one crew member who has no post. `kinds` finished public buildings, nobody at work in them:
## [sim, that person, building ids in the order of `kinds`].
static func _open_posts(kinds: Array) -> Array:
	var s = CW._town(CW.SEED, true)
	var c = s.colony
	CrewT._places(c.cit, c.cit.crew_ids().size() + 2, 3)
	CrewT._food(s, 5000)
	CrewT._sunrise(s)
	var ids: Array = []
	for k in kinds:
		var p: Vector2i = F2.new()._spot(s, k, c.home)
		var id: int = c.place(k, p.x, p.y) if p.x != -1 else 0
		if id > 0:
			c.debug_complete(id)
		ids.append(id)
	var who = null
	for aid in c.cit.crew_ids():
		who = c.agent(int(aid))
		c._release(who)
		who.b = 0
		break
	for id in ids:
		var b = c.building(id)
		if b != null:
			b.workers = 0
	return [s, who, ids]

func test_cross_open_jobs_go_by_building_number(t) -> void:
	var w := _open_posts(["farm", "farm"])
	var c = w[0].colony
	var ids: Array = w[2].duplicate()
	ids.sort()
	t.check(w[1] != null and ids[0] > 0, "a free crew member and two farms: %s" % [ids])
	if w[1] == null or ids[0] <= 0:
		return
	c.cit_host.posts = {ids[1]: 1, ids[0]: 1}          # the higher number was filled in first
	t.check(c.cit_host._take_post(w[1]) and int(w[1].b) == ids[0], "the lowest number first: %d of %s" % [int(w[1].b), ids])
	t.check(c.cit_host.posts == {ids[1]: 1}, "the other job stays open: %s" % [c.cit_host.posts])

func test_cross_no_crew_for_a_quarry_without_rock(t) -> void:
	var w := _open_posts(["quarry"])
	var c = w[0].colony
	var id: int = w[2][0]
	t.check(w[1] != null and id > 0, "a free crew member and a quarry")
	if w[1] == null or id <= 0:
		return
	var b = c.building(id)
	for v in [1, 2, 3]:
		b["dry"] = v
		c.cit_host.posts = {id: 1}
		t.check(not c.cit_host._take_post(w[1]) and int(w[1].b) == 0, "dry %d: nobody goes there" % v)
		t.check(c.cit_host.posts == {id: 1} and int(b.workers) == 0, "dry %d: the job waits: %s" % [v, c.cit_host.posts])
	b["dry"] = 0
	t.check(c.cit_host._take_post(w[1]) and int(w[1].b) == id, "rock again: the job is taken")

# --- homes and idle people ---

func test_cross_a_company_home_is_not_public(t) -> void:
	var w: Array = load("res://tests/test_cit_home_growth.gd").new()._real()
	var c = w[0].colony
	var bid: int = w[2]
	c.cit._set_owner(bid, 0)
	var b = c.building(bid)
	var ids := func(): return c.cit_host.cit_public_homes()[1].map(func(r): return int(r[0]))
	b.erase("eo")
	var beds: int = c.cit_host.cit_public_homes()[0]
	t.check(ids.call().has(bid), "a plain public home is on the list: %s" % [ids.call()])
	for eo in [5, 0]:
		b["eo"] = eo
		t.check(not ids.call().has(bid), "one of account %d is not: %s" % [eo, ids.call()])
		t.check(int(c.cit_host.cit_public_homes()[0]) == beds, "its beds still count")
