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

# --- tilling a field (colony._farm_job, _work) ---

## The tilling of `tk` for farm b is worked to its end; the ground there after it.
static func _tilled(c, b, tk: int) -> int:
	var p := Defs.key_tile(tk)
	c.world.set_tile(p.x, p.y, T.GRASS)
	var a := FL._agent(c, {"k": "farm", "s": "go", "b": int(b.id), "t": tk, "op": "till", "w": true})
	a.work = 1
	for i in 50:
		if a.task.is_empty():
			break
		c._work(a)
	return c.world.tile(p.x, p.y)

func test_cross_till_only_its_own_ground(t) -> void:
	var w := FL._open(21)
	var c = w[1]
	var b = FL._put(c, "farm", w[2].x + 20, w[2].y)
	t.check(b != null and b.field.size() >= 3, "a farm with fields")
	if b == null or b.field.size() < 3:
		return
	var plain := int(b.field[0])
	var lost := int(b.field[1])
	var road := int(b.field[2])
	t.check(_tilled(c, b, plain) == T.FARMLAND, "a field of the farm is tilled")
	b.field.erase(lost)
	t.check(_tilled(c, b, lost) == T.GRASS, "ground the farm gave up on the way stays grass")
	c.roads[road] = true
	t.check(_tilled(c, b, road) == T.GRASS, "a road laid on the way stays a road")
	b.field = [road]
	t.check(c._farm_job(b).is_empty(), "nobody is sent to till a road: %s" % [c._farm_job(b)])
	c.roads.erase(road)
	t.check(c._farm_job(b) == [road, "till"], "without the road they are: %s" % [c._farm_job(b)])
	var gone := {"id": 999999}
	t.check(_tilled(c, gone, plain) == T.GRASS, "the farm is gone: the ground stays as it is")

func test_cross_raising_the_home_is_work(t) -> void:
	var w: Array = load("res://tests/test_cit_home_growth.gd").new()._real()
	var c = w[0].colony
	var aid := int(c.cit.hh.members[int(w[1])][0])
	var a = c.agent(aid)
	c.cit.set_job(aid, DC.Job.NONE, 0)
	c._release(a)
	a.b = 0
	a.task = {}
	t.check(c.cit_host.cit_jobless_adults().has(aid), "nothing to do: on the list of idle people")
	a.task = {"k": "build", "s": "go", "b": int(w[2]), "up": true}
	t.check(not c.cit_host.cit_jobless_adults().has(aid), "building at the family's home: not idle")

# --- the town store (citizens, the market day) ---

func test_cross_store_leaves_an_inherited_site_its_stone(t) -> void:
	var ss = load("res://tests/test_store_sells.gd").new()
	var w: Array = ss._town(400)
	var host = w[0]
	var cit = w[1]
	var h: int = cit.household_ids()[0]
	var first: int = ss._site(host, cit, h, "forager")
	var p: Vector2i = host.free_spot("forager", ss.HostStub.CENTER)
	var second: int = host.cit_place("forager", p.x, p.y, h)
	cit._set_owner(second, h)
	host.cit_building(second)["need_res"][STONE] = 55
	ss._put(host, cit, h, STONE, 60)
	t.check(first > 0 and second > 0 and cit._sites_need(h, STONE) >= 55, "two sites, the second needs 55 stone (%d)" % cit._sites_need(h, STONE))
	var err: String = ss._market(cit)
	t.check(err == "", "the ledger holds: %s" % err)
	t.check(cit.held(h, STONE) >= 55, "the 55 stone stay with the family (%d)" % cit.held(h, STONE))
	t.check(cit.held(h, STONE) < 60, "what is over still pays (%d)" % cit.held(h, STONE))

# --- a player who loads twice (net/session.gd) ---

func test_cross_an_old_answer_does_not_end_the_new_load(t) -> void:
	var p := {"loads": [300, 420], "load_at": 420}
	t.check(not Session._load_answered(p, {"t": "loaded", "u": 300}, 430), "the answer to 300 does not end the load of 420")
	t.check(p.loads == [420], "it is used up all the same: %s" % [p.loads])
	t.check(Session._load_answered(p, {"t": "loaded", "u": 420}, 430), "the answer to 420 does")
	t.check(p.loads == [], "nothing left open: %s" % [p.loads])

# --- words on screens ---

func test_cross_a_company_farm_shows_no_worker_pace(t) -> void:
	var w := FL._open(18)
	var c = w[1]
	var b = FL._put(c, "farm", w[2].x + 20, w[2].y)
	t.check(b != null, "a farm")
	if b == null:
		return
	FL._raise(c, b, 4)
	var said := func(): return "\n".join(ColonyHud.building_lines(w[0], b))
	t.check(said.call().contains("Each worker: "), "the town's indoor farm says the pace: %s" % said.call())
	for eo in [5, 0]:
		b["eo"] = eo
		t.check(not said.call().contains("Each worker: "), "one of account %d does not: %s" % [eo, said.call()])

func scene_test_cross_crew_page_follows_name_and_reason(t) -> void:
	var GP = load("res://tests/test_gov_phone.gd")
	var was := GameTheme.ui_scale
	var m = GP.Rig.main_at(t, "crossfix", GP.PHONES[0], GP._world(false))
	var g = GP.new()._gov(m, "crew")
	t.check(not g.pub_rows.is_empty(), "public buildings are listed")
	if not g.pub_rows.is_empty():
		var id: int = int(g.pub_rows.keys()[0])
		var row: Dictionary = g.pub_rows[id]
		var first: String = (row.get("name", null) as Label).text if row.has("name") else ""
		var b = m.sim.colony.building(id)
		var up := false
		for lv in range(ColonyHud.Levels.lv(b) + 1, ColonyHud.Levels.max_level(b.kind) + 1):
			var old: String = ColonyHud.Levels.name_of(b)
			b["lv"] = lv
			up = ColonyHud.Levels.name_of(b) != old
			if up:
				break
		t.check(up, "a level of %s brings another name" % b.kind)
		g._refresh_pub_staff(m.sim, false)
		var now: String = (g.pub_box.find_child("PubName_%d" % id, true, false) as Label).text
		t.check(now.begins_with(ColonyHud.Levels.name_of(b)), "the row has the new name: '%s', was '%s'" % [now, first])
	GP.Rig.done(m)
	GameTheme.ui_scale = was

func test_cross_a_full_quarry_without_rock_says_why(t) -> void:
	var r := {"staff": 2, "want": 2, "cap": 2, "places": 0, "why": ""}
	t.check(GovScreen.pub_row_why(r) == "No rock left that the crew can reach.", "all staff there: '%s'" % GovScreen.pub_row_why(r))
	r.why = "The rock here is used up."
	t.check(GovScreen.pub_row_why(r) == r.why, "the sim's own words come first: '%s'" % GovScreen.pub_row_why(r))
	r.places = 2
	t.check(GovScreen.pub_row_why(r) == "", "a full building with work has no reason to give")
	r.staff = 1
	t.check(GovScreen.pub_row_why(r) == r.why, "a short one gives it")

func scene_test_cross_crew_page_shows_the_reason(t) -> void:
	var GP = load("res://tests/test_gov_phone.gd")
	var was := GameTheme.ui_scale
	var s = GP._world(false)
	var c = s.colony
	var p: Vector2i = F2.new()._spot(s, "quarry", c.home)
	var id: int = c.place("quarry", p.x, p.y)
	c.debug_complete(id)
	var m = GP.Rig.main_at(t, "crossfix2", GP.PHONES[0], s)
	var g = GP.new()._gov(m, "crew")
	var b = m.sim.colony.building(id)
	t.check(b != null and g.pub_rows.has(id), "the quarry has a row")
	if b != null and g.pub_rows.has(id):
		b["dry"] = 1
		b.workers = ColonyHud.Levels.crew_max(b)
		g._refresh_pub_staff(m.sim, false)
		var row: Dictionary = g.pub_rows[id]
		t.check((row.staff as Label).text.begins_with(GovScreen.PUB_NO_PLACES), "the row: '%s'" % (row.staff as Label).text)
		t.check((row.why as Label).text != "", "and why, with all its staff there: '%s'" % (row.why as Label).text)
		t.check((row.up as Button).disabled and (row.up as Button).tooltip_text != "", "+ is grey and says why")
	GP.Rig.done(m)
	GameTheme.ui_scale = was

class BedsHost extends RefCounted:
	var n := 13
	var counts := 0
	func newcomer_beds() -> int:
		counts += 1
		return n

class BedsColony extends RefCounted:
	var cit_host = BedsHost.new()
	var tick := 0
	func housing_capacity() -> int:
		return 386

func test_cross_beds_for_newcomers_follow_arrivals(t) -> void:
	var c := BedsColony.new()
	var ov = Overview.new()
	t.check(ov._beds_text(c, 298) == "298 / 386,\n13 for newcomers", "before: %s" % ov._beds_text(c, 298))
	c.cit_host.n = 9
	t.check(ov._beds_text(c, 302) == "302 / 386,\n9 for newcomers", "four moved in: %s" % ov._beds_text(c, 302))
	t.check(c.cit_host.counts == 2, "counted once for each number of people, not every time: %d" % c.cit_host.counts)
	ov.free()

func scene_test_cross_open_line_follows_the_berths(t) -> void:
	var R2 = load("res://tests/test_reach2.gd")
	var vk := DT.V_CARGO_PLANE
	var w: Array = R2._with_line(t, DT.P_AIRPORT, vk)
	var s = w[0]
	var lid: int = w[1]
	if lid == 0:
		return
	var p = LinesPanel.new()
	t.root.add_child(p)
	p.command.connect(func(c): s.enqueue(c))
	R2._stock(s, vk, 9)
	p.open(s)
	p.v_pick.select(p.vkinds.find(vk))
	p._vessel_changed()
	p._process(0.0)
	t.check(not p.send_btn.disabled, "a berth is free: Open line is lit ('%s')" % p.preview.text)
	var berths := int(s.transport.port(int(s.transport.line(lid).a)).berths)
	for n in range(2, berths + 1):
		R2._stock(s, vk, 9)
		s.enqueue(Commands.vessel(int(s.tick), lid))
		s.step()
	t.check(R2._on_line(s, lid) == berths, "every berth is taken (%d of %d)" % [R2._on_line(s, lid), berths])
	for i in 80:                              # the list is drawn anew once a second at the latest
		s.step()
	p._process(0.0)
	var why := "%s." % Lines.reason_text(Lines.R_BERTHS, vk)
	t.check(p.send_btn.disabled and p.preview.text == why, "Open line is grey and says why: '%s'" % p.preview.text)
	p.free()

func test_cross_away_card_counts_the_days_of_rest(t) -> void:
	var Away = load("res://tests/test_away.gd")
	var Card = load("res://ui/away_card.gd")
	var s = Away._world(Defs.Difficulty.PEACEFUL, true)
	var day := Defs.DAY_TICKS
	var b := {"born": 0, "came": 0, "built": 0, "tech": 0, "died": {}, "t0": s.tick - 9 * day, "t1": s.tick}
	for row in [[day - 1, ""], [day, "Nobody grew older for 1 day while you were away."], [3 * day + 5, "Nobody grew older for 3 days while you were away."]]:
		s.players[0].away = b.merged({"rest": row[0]})
		var said: String = Card.text(s, 0)
		if row[1] == "":
			t.check(not said.contains("grew older"), "less than a day: nothing said: %s" % said)
		else:
			t.check(said.contains(row[1]), "%d ticks: %s" % [row[0], said])
