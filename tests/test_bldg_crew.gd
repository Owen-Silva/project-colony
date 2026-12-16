extends RefCounted
## Lane bldg-crew: the building panel's crew section (ui/bldg_crew.gd). Citizens off: the " - " / " + " row exactly as
## before and no crew section made. Citizens on, public building: one row per person working there, Add crew sends the
## nearest works crew member Owen has not put anywhere (cit_post); with none free (no crew, all kept) an idle grown-up
## joins and goes (owen-recs), greyed when full; Move opens the Government roster's own picker with the screen closed. Private building: who works there, no
## Add, no Move, the family note.

const Sim = preload("res://sim/sim.gd")
const Defs = preload("res://sim/defs.gd")
const UiApi = preload("res://sim/citizens/ui_api.gd")
const BldgCrew = preload("res://ui/bldg_crew.gd")

## Lane flaky-tests: the scene tests ran on main's random boot seed, and some worlds have no farm site within 14
## tiles of the hero (or no free landed adult), so "a farm" failed on those seeds only. Every test here now lands on
## this fixed world, the same one the other scene tests use. COLONY_BLDGCREW_SEED=<n> overrides it for a seed sweep.
const SCENE_SEED := 4242

static func _seed() -> int:
	var e := OS.get_environment("COLONY_BLDGCREW_SEED")
	return e.to_int() if e.is_valid_int() else SCENE_SEED

func _new_main(t, citizens: bool):
	Sim.citizens_new_worlds = citizens
	var m = load("res://game/main.gd").new()
	m.show_title = false
	m.save_dir = t.tmp_dir + "bldgcrew_saves/"
	m.worlds_dir = t.tmp_dir + "bldgcrew_worlds/"
	t.root.add_child(m)
	m.quick_path = m.save_dir + "quick.json"
	var s = Sim.new()                  # the boot world exactly (Sim.new + new_game, citizens as asked), fixed seed
	s.new_game(_seed())
	Sim.citizens_new_worlds = false
	m._attach(s)                       # no m._process here: the sim runs no tick before each test's own steps
	t.check(m.sim.seed == _seed(), "bldg crew runs on the fixed seed %d" % _seed())
	return m

func _steps(m, n: int) -> void:
	for i in n:
		m.sim.step()

func _press(root: Node, name: String) -> Button:
	var b: Button = root.find_child(name, true, false)
	if b != null and not b.disabled and b.is_visible_in_tree():
		b.pressed.emit()
	return b

## A finished building of `kind` near the hero, owned by household `owner` (0 = public).
func _building(m, kind: String, owner := 0) -> int:
	var s = m.sim
	var h: Vector2i = s.hero_tile()
	for dx in range(-14, 15):
		for dy in range(-14, 15):
			var p := Vector2i(posmod(h.x + dx, Defs.WORLD_W), h.y + dy)
			if Defs.tile_dist(p, h) >= 3 and s.colony.placement_error(kind, p.x, p.y) == "":
				var id: int = s.colony.place_for(kind, p.x, p.y, owner)
				if id > 0:
					s.colony.debug_complete(id)
				return id
	return 0

## n landed adults with no job made works crew, ascending id.
func _crew(m, n: int) -> Array:
	var DC = load("res://sim/citizens/defs_cit.gd")
	var cit = m.sim.colony.cit
	# Lane cit-progress: new worlds open with START_CREW places and families may have joined. Close the places first
	# (a leaver's place is otherwise offered round at once, citizens.gd set_job _crew_call), clear, then open n.
	cit.gov.crew_slots = 0
	for aid in Array(cit.crew_ids()):
		cit.set_job(int(aid), DC.Job.NONE, 0)
	cit.gov.crew_slots = n
	var out: Array = []
	for a in m.sim.colony.agents:
		if out.size() < n and int(a.get("hh", 0)) != 0 and int(a.get("ls", 0)) == 0 and int(a.b) == 0:
			cit.set_job(int(a.id), DC.Job.CREW, 0)
			out.append(int(a.id))
	return out

func _post(m, aid: int, bid: int) -> String:
	return String(m.sim.colony.cit.apply_command({"type": "cit_post", "tick": m.sim.tick, "aid": aid, "bid": bid}))

## Put agent aid `tiles` tiles east of building bid's middle (test setup: the distances Add crew compares).
func _place_agent(m, aid: int, bid: int, tiles: int) -> void:
	var b = m.sim.colony.building(bid)
	var a = m.sim.colony.agent(aid)
	a.x = (int(b.x) * 2 + int(b.w)) * Defs.SUB / 2 + tiles * Defs.SUB
	a.y = (int(b.y) * 2 + int(b.h)) * Defs.SUB / 2

## The people working at bid straight off the agents, ascending id.
func _at(m, bid: int) -> Array:
	var out: Array = []
	for a in m.sim.colony.agents:
		if a != null and int(a.b) == bid:
			out.append(int(a.id))
	out.sort()
	return out

## Lane fs-econ (#4): Add crew with nobody free takes one more works crew place (cit_crew) when a family has an idle
## grown-up. Take those off the queue (so the scene goes on in the world it was written for) and return them.
func _take_hires(m) -> Array:
	var out: Array = []
	var keep: Array = []
	for q in m.sim._queue:
		if String(q.get("type", "")) == "cit_crew":
			out.append(q)
		else:
			keep.append(q)
	m.sim._queue = keep
	return out

## Lane owen-recs (Owen 12-16: "Add crew always takes any idle adult"): before the charter, with no free crew member,
## Add crew sends an idle grown-up (cit_post any, the JOINS toast; + JOINS_NO_PAY at pay 0), never a pinned person and
## never a cit_crew hire. The post is taken off the queue so the rows after this one count their own posts.
func _check_add_joins(t, m, toasts: Array, n0: int, pick: Dictionary, not_ids: Array, label: String) -> void:
	var cit = m.sim.colony.cit
	t.check(not cit.crew_money() and bool(pick.get("join", false)) and int(pick.aid) != 0,
		"%s: before the charter Add picks an idle grown-up to join (%s)" % [label, str(pick)])
	var hires := _take_hires(m)
	var posts := _queued_posts(m)
	var aid := int(posts[0].aid) if posts.size() == 1 else 0
	t.check(posts.size() == 1 and aid == int(pick.aid) and bool(posts[0].get("any", false)),
		"%s: one cit_post any for the picked grown-up %s" % [label, str(posts)])
	t.check(not not_ids.has(aid) and m.sim.colony.cit_host.cit_idle_adults().has(aid),
		"%s: the one sent (%d) is idle and not %s" % [label, aid, str(not_ids)])
	var want: String = BldgCrew.JOINS + (BldgCrew.JOINS_NO_PAY if int(cit.gov.crew_pay) <= 0 else "")
	t.check(toasts.size() == n0 + 1 and toasts[-1] == want, "%s: joins toast %s (want '%s')" % [label, str(toasts.slice(n0)), want])
	t.check(hires.is_empty(), "%s: no cit_crew hire %s" % [label, str(hires)])
	var keep: Array = []
	for q in m.sim._queue:
		if String(q.get("type", "")) != "cit_post":
			keep.append(q)
	m.sim._queue = keep

func _queued_posts(m) -> Array:
	var out: Array = []
	for q in m.sim._queue:
		if String(q.get("type", "")) == "cit_post":
			out.append(q)
	return out

func scene_test_bldg_crew_off_world_unchanged(t) -> void:
	var m = _new_main(t, false)
	_steps(m, 3)
	var h = m.hud_colony
	var farm := _building(m, "farm")
	t.check(farm > 0, "off: a farm (%d)" % farm)
	if farm == 0:
		m.free()
		return
	m.select_building(farm)
	t.check(h.panel.visible and h._workers_row.visible, "off: the - / + row shows")
	t.check(h._workers_label.text == " 0 / %d " % int(Defs.bdef("farm").cap), "off: count '%s'" % h._workers_label.text)
	t.check(h.crew == null and h.panel.find_child("BldgCrew", true, false) == null, "off: no crew section made")
	h.workers_delta.emit(1)
	m._process(0.05)
	_steps(m, 1)
	t.check(int(m.sim.colony.building(farm).workers) == 1, "off: + still adds a worker (%d)" % int(m.sim.colony.building(farm).workers))
	m.free()

func scene_test_bldg_crew_public_rows_add_move(t) -> void:
	var m = _new_main(t, true)
	# Lane cit-progress-2: this test was written for a world that opens with no crew places. With START_CREW the
	# families fill 3 places in the first steps and their queued reviews then pull a hand-made crew member off the
	# crew mid-test (run 48506116721: B gone from the roster). Close the places before the first tick: the world the
	# test was written for, exactly (attach only sets crew_slots; the new-world START_CREW check is test_gov_screen's).
	m.sim.colony.cit.gov.crew_slots = 0
	_steps(m, 3)
	m.cit_ui.sync()
	var s = m.sim
	var h = m.hud_colony
	var toasts: Array = []
	h.crew_toast.connect(func(x: String): toasts.append(x))
	var farm := _building(m, "farm")
	var wc := _building(m, "farm")
	t.check(farm > 0 and wc > 0, "on: two public farms (%d, %d)" % [farm, wc])
	if farm == 0 or wc == 0:
		m.free()
		return
	m.select_building(farm)
	t.check(not h._workers_row.visible, "on: the - / + row is gone")
	t.check(h.crew != null and h.crew.visible and h.crew.add_button.visible, "on: crew section with Add crew")
	# No crew yet: an idle grown-up joins the crew and goes (lane owen-recs)
	if UiApi.cit(s).crew_ids().is_empty():
		var p0 := BldgCrew.add_pick(s, farm)
		_press(h.panel, "CrewAdd")
		_check_add_joins(t, m, toasts, 0, p0, [], "no crew")
	var crew := _crew(m, 3)
	t.check(crew.size() == 3, "3 crew (%d)" % crew.size())
	if crew.size() < 3:
		m.free()
		return
	var a_id: int = crew[0]
	var b_id: int = crew[1]
	var c_id: int = crew[2]
	t.check(_post(m, a_id, wc) == "", "A pinned at the other farm")
	_place_agent(m, a_id, farm, 0)       # pinned, closest of all: never picked
	_place_agent(m, b_id, farm, 10)
	_place_agent(m, c_id, farm, 3)
	var p := BldgCrew.add_pick(s, farm)
	t.check(int(p.aid) == c_id, "Add picks the nearest unpinned (%d, want %d; pinned %d is nearer)" % [int(p.aid), c_id, a_id])
	_press(h.panel, "CrewAdd")
	var q := _queued_posts(m)
	t.check(q.size() == 1 and int(q[-1].aid) == c_id and int(q[-1].bid) == farm, "Add sends cit_post C->farm: %s" % str(q))
	_press(h.panel, "CrewAdd")           # a rapid second click: C is taken, B goes
	q = _queued_posts(m)
	t.check(q.size() == 2 and int(q[-1].aid) == b_id and int(q[-1].bid) == farm, "second Add sends B: %s" % str(q))
	_steps(m, 2)
	m.select_building(farm)
	t.check(int(s.colony.agent(c_id).b) == farm and s.colony.cit_host.pin_of(c_id) == farm, "the sim put C at the farm, kept")
	var want := _at(m, farm)
	var got: Array = h.crew.rows.keys()
	got.sort()
	t.check(got == want and want == [b_id, c_id], "rows match who works there: %s vs %s" % [str(got), str(want)])
	for aid in want:
		var row: Node = h.crew.rows[aid]
		t.check(row.find_child("CrewAtMove_%d" % aid, true, false) != null, "row %d has Move" % aid)
	t.check(h.crew._head.text.ends_with("2/%d" % int(Defs.bdef("farm").cap)), "head: '%s'" % h.crew._head.text)
	# Full: Add says so, sends nothing
	var n0 := toasts.size()
	_press(h.panel, "CrewAdd")
	t.check(toasts.size() == n0 and h.crew.add_button.disabled and h.crew.add_why.text.contains("is full")
		and h.crew.add_why.text == BldgCrew.add_refusal(s, farm),
		"full: greyed '%s', no toast %s" % [h.crew.add_why.text, str(toasts.slice(n0))])
	t.check(_queued_posts(m).is_empty(), "full: nothing sent")
	# Everyone kept somewhere: Add at the other farm (room) never moves a pinned person; an idle grown-up joins instead
	m.select_building(wc)
	var n1 := toasts.size()
	var p1 := BldgCrew.add_pick(s, wc)
	_press(h.panel, "CrewAdd")
	_check_add_joins(t, m, toasts, n1, p1, [a_id, b_id, c_id], "all pinned")
	t.check(h.crew.rows.keys() == [a_id], "the other farm's row is A (%s)" % str(h.crew.rows.keys()))
	# Move: the Government roster's own picker, with the screen closed
	m.select_building(farm)
	var g = m.cit_ui.gov
	_press(h.panel, "CrewAtMove_%d" % c_id)
	t.check(g.picker_open() and g.picker_aid == c_id and not g.is_open(), "Move opens the roster's picker for C, screen closed")
	t.check(g.picker.get_parent() == g and g.picker.theme == g.root.theme, "the picker stands alone, themed as the screen")
	var pb: Button = g.find_child("PickB_%d" % farm, true, false)
	t.check(pb != null and pb.text.contains("works here now"), "the picker lists their farm: '%s'" % (pb.text if pb else "none"))
	t.check(g.find_child("PickB_%d" % wc, true, false) != null, "the picker lists the other farm")
	_press(g, "PickAuto")
	t.check(not g.picker_open() and g.picker.get_parent() == g.root and g.picker.theme == null, "a pick closes it, back under the screen")
	t.check(g.sent[-1].type == "cit_post" and int(g.sent[-1].aid) == c_id and int(g.sent[-1].bid) == 0, "Back to auto sent: %s" % str(g.sent[-1]))
	_steps(m, 2)
	m.select_building(farm)
	t.check(s.colony.cit_host.pin_of(c_id) == 0, "C is back to auto")
	var lab: Label = (h.crew.rows[c_id] as Node).get_child(1)
	t.check(not lab.text.contains("kept here"), "C's row is no longer kept: '%s'" % lab.text)
	# Move then Esc: closes the picker only
	_press(h.panel, "CrewAtMove_%d" % b_id)
	m.escape()
	t.check(not g.picker_open() and h.panel.visible, "Esc closes the picker, the panel stays")
	# The roster's own Move still opens it under the screen
	m.cit_ui._open_gov()
	g.show_tab("crew")
	g.refresh()
	_press(g.root, "CrewMove_%d" % b_id)
	t.check(g.picker_open() and g.picker.get_parent() == g.root, "the roster's Move: picker under the open screen")
	g.close()
	t.check(not g.picker_open(), "closing the screen closes it")
	m.free()

func scene_test_bldg_crew_private(t) -> void:
	var m = _new_main(t, true)
	_steps(m, 3)
	m.cit_ui.sync()
	var s = m.sim
	var h = m.hud_colony
	var who := 0
	for a in s.colony.agents:
		if int(a.get("hh", 0)) != 0 and int(a.get("ls", 0)) == 0 and int(a.b) == 0:
			who = int(a.id)
			break
	t.check(who != 0, "a landed adult")
	if who == 0:
		m.free()
		return
	var hid := int(s.colony.agent(who).hh)
	var pf := _building(m, "farm", hid)
	t.check(pf > 0 and int(s.colony.building(pf).own) == hid, "a farm of their family (%d)" % pf)
	if pf == 0:
		m.free()
		return
	s.colony.agent(who).b = pf                    # test setup: they work their family's farm
	s.colony.building(pf).workers = 1
	m.select_building(pf)
	var crest := int(UiApi.cit(s).hh.crest[hid])
	t.check(not h._workers_row.visible and h.crew != null and h.crew.visible, "private: crew section, no - / +")
	t.check(h.crew.rows.keys() == [who], "private: the row is the family member (%s)" % str(h.crew.rows.keys()))
	t.check(h.panel.find_child("CrewAtMove_%d" % who, true, false) == null, "private: no Move")
	t.check(not h.crew.add_button.visible, "private: no Add crew")
	t.check(h.crew._note.visible and h.crew._note.text == BldgCrew.PRIVATE_NOTE % crest, "private: note '%s'" % h.crew._note.text)
	h.crew.add_crew()
	t.check(_queued_posts(m).is_empty(), "private: Add sends nothing even if called")
	m.free()

## Lane fs-int (d): a public building at its Stop at target (play smoke5 a_18: "Status: target reached", "Nobody works
## here yet 0/3", Add crew lit): the panel says it stopped at the target and that crew come back below it; the crew
## head drops "yet"; Add crew carries the same explanation (or its refusal, which wins).
func scene_test_bldg_crew_at_stop_target_explained(t) -> void:
	var m = _new_main(t, true)
	m.sim.colony.cit.gov.crew_slots = 0
	_steps(m, 3)
	m.cit_ui.sync()
	var s = m.sim
	var id := _building(m, "woodcutter")
	t.check(id > 0, "a public woodcutter")
	if id == 0:
		m.free()
		return
	var b: Dictionary = s.colony.building(id)
	b["target"] = 5
	var r: int = load("res://sim/automation.gd").output_res(s.colony, b)
	s.colony.stock[r] = 100
	t.check(s.colony.building_status(b) == "target reached", "the sim reads the woodcutter at its target ('%s')" % s.colony.building_status(b))
	var lines: Array = m.hud_colony.s3_lines(s, b, Defs.bdef(b.kind))
	var txt := "\n".join(lines)
	t.check(txt.contains("Status: paused till below 5") and not txt.contains("target reached"),
		"status says stopped at the target and when crew return: '%s'" % txt)
	m.select_building(id)
	var cr = m.hud_colony.crew
	t.check(cr != null and cr._head.text.begins_with(BldgCrew.NOBODY_TARGET), "crew head at target: '%s'" % (cr._head.text if cr != null else "-"))
	if cr != null:
		var why: String = BldgCrew.add_refusal(s, id)
		var want: String = why if why != "" else BldgCrew.AT_TARGET
		t.check(cr.add_why.text == want and cr.add_why.visible, "Add crew line at target: '%s' (want '%s')" % [cr.add_why.text, want])
	# Below the target again: the plain words come back.
	s.colony.stock[r] = 0
	m.select_building(id)
	m.hud_colony.crew.show_building(s, b)
	t.check(not m.hud_colony.crew._head.text.begins_with(BldgCrew.NOBODY_TARGET), "head still says at target below it: '%s'" % m.hud_colony.crew._head.text)
	m.free()
