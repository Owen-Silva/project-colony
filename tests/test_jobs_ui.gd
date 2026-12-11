extends RefCounted
## Lane v021-J4: the jobs and housing UI. Wage jobs on: the HUD people chip shows exactly the sim's counts (the four
## parts sum to the people), a private building shows the "Private: owned by Family N" badge and no rule controls
## (no automation rules, no Add crew, no Move), a public one the "Public" badge; hired staff rows carry skill and wage,
## an open job its line; a school / clinic / listed house its own lines. Wage jobs off: the HUD status line, the
## building panel and the crew section are exactly as before (no badge, no skill rows, no opening, no people chip).
## Test hires and openings are set directly (organic hiring is 0 until the jobs balance lane lands).

const Sim = preload("res://sim/sim.gd")
const Defs = preload("res://sim/defs.gd")
const DC = preload("res://sim/citizens/defs_cit.gd")
const UiApi = preload("res://sim/citizens/ui_api.gd")
const HostColony = preload("res://sim/citizens/host_colony.gd")
const Hud = preload("res://ui/colony_hud.gd")
const BldgCrew = preload("res://ui/bldg_crew.gd")
const PeopleScreen = preload("res://ui/people_screen.gd")

const SCENE_SEED := 4242

func _new_main(t, citizens: bool, jobs: bool):
	Sim.citizens_new_worlds = citizens
	HostColony.jobs_new_worlds = jobs
	var m = load("res://game/main.gd").new()
	m.show_title = false
	m.save_dir = t.tmp_dir + "jobsui_saves/"
	m.worlds_dir = t.tmp_dir + "jobsui_worlds/"
	t.root.add_child(m)
	m.quick_path = m.save_dir + "quick.json"
	var s = Sim.new()
	s.new_game(SCENE_SEED)
	Sim.citizens_new_worlds = false
	HostColony.jobs_new_worlds = false
	m._attach(s)
	if jobs and not UiApi.jobs_on(m.sim):          # a world made before the setting reached it: switch on in place
		HostColony.jobs_after_load(m.sim, true)
	t.check(UiApi.jobs_on(m.sim) == jobs, "jobs %s as asked" % ("on" if jobs else "off"))
	return m

func _steps(m, n: int) -> void:
	for i in n:
		m.sim.step()

## A finished building of `kind` near the hero, owned by household `owner` (0 = public). 0 = no site.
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

## Landed adults (a family, no building yet), ascending ids.
func _adults(m) -> Array:
	var out := []
	for a in m.sim.colony.agents:
		if a != null and int(a.get("hh", 0)) != 0 and int(a.get("ls", 0)) == 0:
			out.append(int(a.id))
	return out

func _hud_refresh(m, sel := 0) -> void:
	var h = m.hud_colony
	h._people_next = 0                  # the chip polls every CIT_POLL_MS: read now
	h.refresh(m.sim, sel)

func _badge_word(h) -> String:
	if h._badge == null or not h._badge.visible:
		return ""
	return String((h._badge.get_node("Word") as Label).text)

func _visible(root: Node, name: String) -> bool:
	var n = root.find_child(name, true, false)
	return n != null and (n as Control).is_visible_in_tree()

func scene_test_jobs_ui_chip_counts(t) -> void:
	var m = _new_main(t, true, true)
	if not UiApi.jobs_on(m.sim):
		m.free()
		return
	_steps(m, 30)
	m.cit_ui.sync()
	var s = m.sim
	var h = m.hud_colony
	_hud_refresh(m)
	var p: PackedInt32Array = UiApi.people_parts(s)
	t.check(h.people == p, "chip parts are the sim's (%s vs %s)" % [str(h.people), str(p)])
	var n := 0
	for a in s.colony.agents:
		n += int(a != null)
	t.check(p[0] == n, "chip total %d = the colony's people %d (families' members: %d)" % [p[0], n, UiApi.people(s)])
	t.check(p[0] > 0 and p[1] + p[2] + p[3] + p[4] == p[0], "the four parts sum to the total (%s)" % str(p))
	# lane v021-uipolish: the colony overview's People card counts the chip's groups (its Working = the chip's work)
	m.overview.refresh(s)
	var ov: Dictionary = m.overview.values
	var got := [int((ov["Colonists"] as Label).text), int((ov["Working"] as Label).text), int((ov["At school"] as Label).text),
		int((ov["Looking for work"] as Label).text), int((ov["Home/kids"] as Label).text)]
	t.check(got == Array(p), "overview People = the chip (%s vs %s)" % [str(got), str(p)])
	t.check(not (ov["Idle"] as Label).get_parent().visible and not (ov["Resting"] as Label).get_parent().visible,
		"overview: Unassigned / Resting step aside with jobs on")
	var full := Hud.people_text(p)
	var short := Hud.people_text(p, true)
	t.check(h.res_label.text.begins_with(full) or h.res_label.text.begins_with(short),
		"the status line leads with the chip ('%s')" % h.res_label.text)
	t.check(h.res_label.tooltip_text == Hud.people_tip(p), "the chip's hover names each group")
	# a direct seat and a direct hire move the counts the same way in sim and chip
	var ad := _adults(m)
	t.check(ad.size() >= 2, "two landed adults (%d)" % ad.size())
	if ad.size() >= 2:
		var c = UiApi.cit(s)
		var hid := int(s.colony.agent(ad[0]).hh)
		var farm := _building(m, "farm", hid)
		var other := 0
		for aid in ad:
			if int(s.colony.agent(aid).hh) != hid:
				other = aid
				break
		if farm > 0 and other > 0:
			c.jobs.hire(c, other, farm, 6, int(c.host.cit_day()))
			_hud_refresh(m)
			var p2: PackedInt32Array = UiApi.people_parts(s)
			t.check(h.people == p2 and p2[1] + p2[2] + p2[3] + p2[4] == p2[0], "after a hire the chip is still the sim's (%s)" % str(p2))
			t.check(int(s.colony.agent(other).job) == DC.Job.HIRED, "the hire took (job %d)" % int(s.colony.agent(other).job))
	m.free()

func scene_test_jobs_ui_private_no_rules(t) -> void:
	var m = _new_main(t, true, true)
	if not UiApi.jobs_on(m.sim):
		m.free()
		return
	_steps(m, 3)
	m.cit_ui.sync()
	var s = m.sim
	var h = m.hud_colony
	var c = UiApi.cit(s)
	var ad := _adults(m)
	t.check(not ad.is_empty(), "a landed adult")
	if ad.is_empty():
		m.free()
		return
	var hid := int(s.colony.agent(ad[0]).hh)
	var other := 0
	for aid in ad:
		if int(s.colony.agent(aid).hh) != hid:
			other = aid
			break
	var pf := _building(m, "farm", hid)
	var pub := _building(m, "farm")
	t.check(pf > 0 and pub > 0, "a private farm %d and a public farm %d" % [pf, pub])
	if pf == 0 or pub == 0:
		m.free()
		return
	if other > 0:
		c.jobs.hire(c, other, pf, 7, int(c.host.cit_day()))
	var j = c.jobs                                        # test setup: an open job at the private farm
	if j.opening_index(pf) < 0:
		var at: int = j.op_bid.bsearch(pf)
		j.op_bid.insert(at, pf)
		j.op_wage.insert(at, 6)
		j.op_day.insert(at, int(c.host.cit_day()))
		j.op_skill.insert(at, DC.skill_of_kind("farm"))
	m.select_building(pf)
	_hud_refresh(m, pf)
	var crest := int(c.hh.crest[hid])
	var w := _badge_word(h)
	t.check(w.begins_with("Private: owned by Family %d" % crest), "private badge '%s'" % w)
	t.check(not h.auto.visible, "private: no automation rules")
	t.check(not _visible(h.panel, "CrewAdd"), "private: no Add crew")
	t.check(h.panel.find_child("CrewAtMove_*", true, false) == null, "private: no Move")
	if other > 0:
		var tail = h.panel.find_child("CrewSkill_%d" % other, true, false)
		t.check(tail != null and String(tail.text).find("meals/day") >= 0, "the hire's row has skill and wage ('%s')"
			% (String(tail.text) if tail != null else "none"))
	var op = h.panel.find_child("CrewOpening", true, false)
	t.check(op != null and op.visible and String(op.text).begins_with("1 opening: 6 meals/day"), "the opening line ('%s')"
		% (String(op.text) if op != null else "none"))
	t.check(op != null and String(op.text).find("Anyone can start") < 0 and String(op.text).find(BldgCrew.NO_NEEDS) >= 0,
		"the opening says no training is needed ('%s')" % (String(op.text) if op != null else "none"))
	# lane v021-uipolish: a family's own building can't be removed: no hint, no Cancel, and hold-to-remove refuses it
	t.check(not h._hint.visible, "private: no remove hint ('%s')" % h._hint.text)
	t.check(Hud.family_keeps(s, s.colony.building(pf)), "private: family_keeps")
	t.check(not Hud.family_keeps(s, s.colony.building(pub)), "public: not family_keeps")
	for bid in [pf, pub]:                                  # the hero stands on it (in reach), then left-presses it
		var pb = s.colony.building(bid)
		var bt := Vector2i(int(pb.x), int(pb.y))
		s.hero_x = bt.x * Defs.SUB + Defs.SUB / 2
		s.hero_y = bt.y * Defs.SUB + Defs.SUB / 2
		t.check(m.building_at(bt) == bid, "building %d sits on its tile %s" % [bid, bt])
		m._left_press(m.tile_to_screen(bt))
		if bid == pf:
			t.check(m._left_mode != "decon" and m._decon_id == 0, "private: hold-to-remove doesn't start ('%s')" % m._left_mode)
		else:
			t.check(m._left_mode == "decon" and m._decon_id == pub, "public: hold-to-remove starts ('%s')" % m._left_mode)
		m._left_released()
	m.select_building(pub)
	_hud_refresh(m, pub)
	w = _badge_word(h)
	t.check(w.begins_with("Public"), "public badge '%s'" % w)
	t.check(h._hint.visible and h._hint.text.begins_with("Hold left click to remove"), "public: remove hint ('%s')" % h._hint.text)
	t.check(_visible(h.panel, "CrewAdd"), "public: Add crew shows")
	t.check(h.panel.find_child("CrewOpening", true, false) == null or not _visible(h.panel, "CrewOpening"), "public: no opening line")
	m.free()

func scene_test_jobs_ui_school_clinic_house(t) -> void:
	var m = _new_main(t, true, true)
	if not UiApi.jobs_on(m.sim):
		m.free()
		return
	_steps(m, 3)
	m.cit_ui.sync()
	var s = m.sim
	var h = m.hud_colony
	var c = UiApi.cit(s)
	s.colony.tech.unlock("writing")
	s.colony.tech.unlock("medicine")
	var sch := _building(m, "school")
	t.check(sch > 0, "a school (%d)" % sch)
	var sc = c.schools
	if sch > 0 and sc != null:
		if sc._row(sch) < 0:
			sc.on_building_done(c, sch, "school")
		var i: int = sc._row(sch)
		t.check(i >= 0, "the school has a row")
		if i >= 0:
			sc.staff[i] = 2                               # test setup: two teachers at the last sunrise
			# lane v021-uipolish: a pupil's Work line names Learning, not their best skill
			var kid := 0
			for a in s.colony.agents:
				if a != null and int(a.get("ls", 0)) == 1 and int(a.get("hh", 0)) != 0 and sc.seat_of(int(a.id)) <= 0:
					kid = int(a.id)
					break
			t.check(kid > 0, "a landed child")
			if kid > 0 and sc.free_units(sch) > 0:
				var day := int(c.host.cit_day())
				c.sk.set_level(kid, DC.SK_FARM, 40, day)
				c.sk.set_level(kid, DC.SK_LEARN, 12, day)
				sc._seat(c, kid, i, DC.CRED_SCHOOL, true, day)
				var ln := PeopleScreen.member_line(s, s.colony.agent(kid))
				t.check(ln.begins_with("at the school") and ln.find("Learning 12") >= 0 and ln.find("Farming") < 0,
					"the pupil's line names Learning ('%s' from '%s')" % [ln, UiApi.member_jobs(s, s.colony.agent(kid))])
				var fw := PeopleScreen.family_work(s, int(s.colony.agent(kid).hh))
				t.check(fw.find("Learning 12") >= 0, "the family card's Work row has it ('%s')" % fw)
			# v021-int hooks: a child holding Job.STUDY (a.jt = the school) reads as a pupil even before a seat row
			var kid2 := 0
			for a in s.colony.agents:
				if a != null and int(a.get("ls", 0)) == 1 and int(a.get("hh", 0)) != 0 and sc.seat_of(int(a.id)) <= 0:
					kid2 = int(a.id)
					break
			if kid2 > 0:
				var day2 := int(c.host.cit_day())
				c.sk.set_level(kid2, DC.SK_FARM, 40, day2)
				c.sk.set_level(kid2, DC.SK_LEARN, 9, day2)
				var a2: Dictionary = s.colony.agent(kid2)
				var job0 := int(a2.get("job", 0))
				var jt0 := int(a2.get("jt", 0))
				a2.job = DC.Job.STUDY
				a2.jt = sch
				var ln2 := PeopleScreen.member_line(s, a2)
				t.check(ln2.begins_with("studying") and ln2.find("Learning 9") >= 0 and ln2.find("Farming") < 0,
					"a Job.STUDY child's line names Learning ('%s')" % ln2)
				a2.job = job0
				a2.jt = jt0
		m.select_building(sch)
		_hud_refresh(m, sch)
		t.check(h._info.text.find("Teachers: 2") >= 0, "school lines ('%s')" % h._info.text)
		t.check(_badge_word(h).begins_with("Public"), "the school is public")
	var cl := _building(m, "clinic")
	t.check(cl > 0, "a clinic (%d)" % cl)
	if cl > 0:
		m.select_building(cl)
		_hud_refresh(m, cl)
		t.check(h._info.text.find("Nurses:") >= 0, "clinic lines ('%s')" % h._info.text)
	# a listed house: a family's spare, for sale
	var ad := _adults(m)
	if not ad.is_empty():
		var hid := int(s.colony.agent(ad[0]).hh)
		var hb := 0
		for kind in ["house", "shelter"]:
			hb = _building(m, kind, 0)        # built public (an owned home's family moves in when it is done) ...
			if hb > 0:
				c._set_owner(hb, hid)          # ... then handed over as a spare
				break
		t.check(hb > 0, "a house of Family %d (%d)" % [int(c.hh.crest[hid]), hb])
		if hb > 0:
			var hs = c.hh.hs()
			var ok: bool = hs.claim_spare(c, hid, hb, 1)        # Housing.Mode.SALE
			t.check(ok, "the house is on the market")
			m.select_building(hb)
			_hud_refresh(m, hb)
			t.check(h._info.text.find("For sale:") >= 0 and h._info.text.find("Owner: Family") >= 0,
				"house lines ('%s')" % h._info.text)
			var hl := UiApi.houses_listed(s)
			t.check(hl.x >= 1, "houses for sale counted (%s)" % str(hl))
			var hn := UiApi.houses_note(s, hid)
			t.check(hn.contains("1 for sale"), "the family card's Owns row names the listing ('%s')" % hn)
	m.free()

func scene_test_jobs_ui_off_unchanged(t) -> void:
	for citizens in [false, true]:
		var m = _new_main(t, citizens, false)
		_steps(m, 3)
		if citizens:
			m.cit_ui.sync()
		var s = m.sim
		var h = m.hud_colony
		_hud_refresh(m)
		var c = s.colony
		t.check(h.res_label.text == Hud.status_text(c, Hud.idle_parts(c)), "off (citizens %s): the status line as before ('%s')"
			% [citizens, h.res_label.text])
		t.check(h.people.is_empty() or h.people[0] == 0, "off: no people chip parts")
		var farm := _building(m, "farm")
		t.check(farm > 0, "off: a farm (%d)" % farm)
		if farm > 0:
			m.select_building(farm)
			_hud_refresh(m, farm)
			t.check(_badge_word(h) == "" and h.panel.find_child("OwnBadge", true, false) == null, "off: no ownership badge")
			t.check(h.panel.find_child("CrewOpening", true, false) == null, "off: no opening line")
			t.check(h.panel.find_child("CrewSkill_*", true, false) == null, "off: no skill rows")
			var base := preload("res://game/ownership_view.gd").with_own_line(s, c.building(farm), "")
			t.check(base == "" or h._info.text.find(base) >= 0, "off: the own line as before")
			t.check(h._info.text.find("Teachers") < 0 and h._info.text.find("Public:") < 0, "off: no jobs lines")
			m.overview.refresh(s)
			var ov: Dictionary = m.overview.values
			t.check(not (ov["At school"] as Label).get_parent().visible and (ov["Idle"] as Label).get_parent().visible,
				"off: the overview's People rows as before")
			if citizens:   # lane v021-uipolish: with jobs off a family's building stays removable, as before
				var own := 0
				for a in s.colony.agents:
					if a != null and int(a.get("hh", 0)) > 0:
						own = int(a.hh)
						break
				var pf := _building(m, "farm", own) if own > 0 else 0
				if pf > 0:
					m.select_building(pf)
					_hud_refresh(m, pf)
					t.check(not Hud.family_keeps(s, c.building(pf)) and h._hint.visible
						and h._hint.text.begins_with("Hold left click to remove"), "off: a family's farm keeps its remove hint ('%s')" % h._hint.text)
		if citizens:
			var ad := _adults(m)
			var hid := int(s.colony.agent(ad[0]).hh) if not ad.is_empty() else 0
			t.check(hid > 0 and UiApi.jobs_summary(s) == "" and UiApi.home_tenure(s, hid) == ""
				and UiApi.houses_note(s, hid) == "" and UiApi.family_work(s, hid) == "",
				"off: no jobs rows on the family card (Family hid %d)" % hid)
		m.free()

## Lane v021-uipolish: the family card's Owns row counts ("2 Houses", not "2 House").
func test_jobs_ui_plural_names(t) -> void:
	var want := {"House": "Houses", "Shelter": "Shelters", "Ranch": "Ranches", "Smithy": "Smithies",
		"University": "Universities", "Barracks": "Barracks", "Engine works": "Engine works", "Storage": "Storage",
		"Research hut": "Research huts"}
	for nm in want:
		t.check(PeopleScreen.plural_name(nm) == want[nm], "plural of %s: '%s'" % [nm, PeopleScreen.plural_name(nm)])
