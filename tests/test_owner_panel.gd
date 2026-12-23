extends RefCounted
## Lane owner-panel: what the building panel and the hover card say about a building's owner, and which controls the panel
## offers, for every kind of owner: public, a family's, a gone family's, a company's, a closed company's, and a public work
## the state ordered through the economy. Before, everything the economy built read "Public" and offered Add crew, which
## the sim refuses there.

const Sim = preload("res://sim/sim.gd")
const Defs = preload("res://sim/defs.gd")
const DE = preload("res://sim/econ/defs_econ.gd")
const CE = preload("res://sim/econ/commands_econ.gd")
const Contract = preload("res://ui/contract.gd")
const EconUi = preload("res://ui/econ/econ_ui.gd")
const HostColony = preload("res://sim/citizens/host_colony.gd")
const LevelsPanel = preload("res://ui/levels_panel.gd")
const Levels = preload("res://sim/levels.gd")
const OwnershipView = preload("res://game/ownership_view.gd")
const ViewApi = preload("res://sim/citizens/view_api.gd")
const CitFood = preload("res://tests/test_cit_food.gd")
const JobsUi = preload("res://tests/test_jobs_ui.gd")
const CitCharter = preload("res://tests/test_citizens_charter.gd")
const TC = preload("res://tests/test_charter.gd")
const Charter = preload("res://sim/charter.gd")

const FIRM := 48 + 1                 # a company's account (DE.ACC_FIRM + its number)
const STATE := 0                     # DE.ACC_GOV
const GONE := 99999                  # a household number nobody has

const NO_NAME := "Company building. The company hires its own staff."
const CLOSED_NO_NAME := "Closed company. You can remove it, with no refund."
const STATE_LINE := "Public work: the government ordered it. No crew can be sent here."

func _econ(s, kind: String, acct: int) -> int:
	var c = s.colony
	for off: Vector2i in c._rings(30):
		if maxi(absi(off.x), absi(off.y)) < 5:
			continue
		var p := Vector2i(posmod(c.home.x + off.x, Defs.WORLD_W), c.home.y + off.y)
		if c.placement_error(kind, p.x, p.y) == "":
			var id: int = c.econ_place(kind, Defs.tkey(p.x, p.y), acct, 1)
			if id > 0:
				return id
	return 0

static func _cell(b: Dictionary) -> int:
	return Defs.tkey(int(b.x), int(b.y))

## One finished farm per kind of owner: {name: id}. Family = the first household alive.
func _six(t, s, make: Callable) -> Dictionary:
	var c = s.colony
	var out := {"public": int(make.call("farm")), "family": int(make.call("farm")), "gone": int(make.call("farm")),
		"company": _econ(s, "farm", FIRM), "closed": _econ(s, "farm", FIRM + 1), "state": _econ(s, "farm", STATE)}
	for k in out:
		t.check(int(out[k]) > 0, "%s farm stands" % k)
		if int(out[k]) <= 0:
			return {}
	c.building(out.family).own = int(c.cit.household_ids()[0])
	c.building(out.gone).own = GONE
	c.econ_abandon(_cell(c.building(out.closed)), 0)
	return out

func test_owner_panel_lines(t) -> void:
	var f = CitFood.new()
	var s = f._world()
	f._crew(s, 2)
	var c = s.colony
	var ids := _six(t, s, func(kind): return f._build(s, kind))
	if ids.is_empty():
		return
	var cr := ViewApi.crest(s, int(c.building(ids.family).own))
	t.check(cr > 0, "the family has a number")
	var want := {
		"public": "Public - the government's. Your works crew work here.",
		"family": "Private - run by Family %d. The government can't set its work." % cr,
		"company": NO_NAME, "closed": CLOSED_NO_NAME, "state": STATE_LINE}
	for k in want:
		var got: String = OwnershipView.own_line(s, c.building(ids[k]))
		t.check(got == want[k], "%s: '%s'" % [k, got])
	t.check(OwnershipView.own_line(s, c.building(ids.gone)).begins_with("Private"), "gone family: private")
	var crew := {"public": "", "family": "Your works crew can't work here: it's Family %d's." % cr,
		"gone": "Your works crew can't work here: it's private.",
		"company": "Your works crew can't work here: a company runs it.",
		"closed": "Your works crew can't work here: the company closed.",
		"state": "Your works crew can't work here."}
	for k in crew:
		var got: String = OwnershipView.crew_line(s, c.building(ids[k]))
		t.check(got == crew[k], "%s, crew selected: '%s'" % [k, got])
	# the sim agrees with every line: only the public farm takes staff; nothing the economy built does
	for k in ["public", "company", "closed", "state"]:
		var b = c.building(ids[k])
		var had: bool = b.has("eo")
		t.check(had == (k != "public"), "%s: economy building = %s" % [k, had])
	t.check(c.company_keeps(c.building(ids.company)), "sim: a working company keeps its building")
	t.check(not c.company_keeps(c.building(ids.closed)), "sim: a closed company's can be removed")

func test_owner_panel_levels_text(t) -> void:
	var s = Sim.new()
	s.new_game(4242)
	s.step()
	var c = s.colony
	var a := _econ(s, "house", FIRM)
	var z := _econ(s, "house", FIRM + 1)
	t.check(a > 0 and z > 0, "two company houses")
	if a <= 0 or z <= 0:
		return
	c.econ_abandon(_cell(c.building(z)), 0)
	var want := {a: "Company-owned. Next: ", z: "Closed company. Next: "}
	for id in want:
		var st: Dictionary = LevelsPanel.state(c, c.building(id))
		var txt := "\n".join(PackedStringArray(st.lines))
		t.check(txt.contains(want[id]) and not txt.contains("Public"), "levels: '%s'" % txt)
		t.check(txt.contains("The company upgrades it") == (id == a), "only a working company upgrades it: '%s'" % txt)
		t.check(String(st.button) == "Upgrade to level 2", "the government's Upgrade stays: '%s'" % st.button)
		# rel-fix-net 3: a working company's building is not the government's to grow, and the panel and the sim say so
		t.check((String(st.why) == "Can't upgrade: " + c.COMPANY_KEEPS_REASON) == (id == a), "refused in the panel: '%s'" % st.why)
		t.check(not (id == a and txt.contains("What it needs")), "no list of what the town must bring: '%s'" % txt)
		var e: String = Levels.apply_upgrade(c, {"id": id, "to": 2})
		t.check((e == c.COMPANY_KEEPS_REASON) == (id == a) and (id != a or not c.building(id).has("up")), "and by the sim: '%s'" % e)
	var b = c.building(a)                # its own expansion goes on as before
	c.econ_upgrade_begin(_cell(b), FIRM, 2)
	c.econ_upgrade_end(_cell(b), true)
	t.check(Levels.lv(b) == 2 and int(b.eo) == FIRM, "the company grows it itself: level %d" % Levels.lv(b))

class Pl:
	var colony
class Mp:
	var colony
	var players := []

## Friends' games: families are numbered per colony. A visitor's own family farm names the visitor's family, whoever hosts.
func test_owner_panel_visitor(t) -> void:
	var f = CitFood.new()
	var host = f._world()
	var mine = f._world(CitFood.SEED + 1)
	f._crew(host, 1)
	f._crew(mine, 2)
	var id: int = f._build(mine, "farm")
	t.check(id > 0, "a farm in the visitor's colony")
	if id <= 0:
		return
	var b = mine.colony.building(id)
	var hid := int(mine.colony.cit.household_ids()[-1])
	b.own = hid
	host.colony.cit.hh.crest[mini(hid, host.colony.cit.hh.crest.size() - 1)] = 77   # the host's household of that number
	var mp := Mp.new()
	mp.colony = host.colony
	for s in [host, mine]:
		var p := Pl.new()
		p.colony = s.colony
		mp.players.append(p)
	Contract.me_override = 1
	var got: String = OwnershipView.own_line(mp, b)
	var com := _econ(mine, "farm", FIRM)
	var cl: String = OwnershipView.own_line(mp, mine.colony.building(com)) if com > 0 else "no room"
	Contract.me_override = -1
	t.check(got == OwnershipView.own_line(mine, b) and got.contains("Family %d." % ViewApi.crest(mine, hid)),
		"visitor's family: '%s'" % got)
	t.check(cl == NO_NAME, "visitor's company: '%s'" % cl)

## The real panel: every control for every owner, with wage jobs on and off.
func _controls(t, jobs: bool) -> void:
	var m = JobsUi.new()._new_main(t, true, jobs)
	var s = m.sim
	var ju = JobsUi.new()
	for i in 600:                        # the first families land
		if not s.colony.cit.household_ids().is_empty():
			break
		s.step()
	t.check(not s.colony.cit.household_ids().is_empty(), "a family lives here")
	if s.colony.cit.household_ids().is_empty():
		m.free()
		return
	var ids := _six(t, s, func(kind): return ju._building(m, kind))
	if ids.is_empty():
		m.free()
		return
	s.colony.tech.unlock_all(true)       # the rules rows show
	var h = m.hud_colony
	var tag := "jobs %s" % ("on" if jobs else "off")
	# [Add crew, Fire staff, crew section, rules, remove hint]
	var want := {"public": [true, true, true, true, true], "family": [false, false, true, false, not jobs],
		"gone": [false, false, true, false, true], "company": [false, false, false, false, false],
		"closed": [false, false, false, false, true], "state": [false, false, false, false, true]}
	for k in want:
		m.select_building(ids[k])
		var got := [ju._visible(h, "CrewAdd"), ju._visible(h, "CrewFireStaff"), h.crew != null and h.crew.is_visible_in_tree(),
			h.auto.is_visible_in_tree(), h._hint.is_visible_in_tree()]
		t.check(got == want[k], "%s, %s: add, fire, crew, rules, remove = %s, want %s" % [tag, k, got, want[k]])
		t.check(not h._workers_row.is_visible_in_tree(), "%s, %s: no - / + row" % [tag, k])
	var lines := {"company": NO_NAME, "closed": CLOSED_NO_NAME, "state": STATE_LINE}
	for k in lines:
		m.select_building(ids[k])
		var txt: String = ju._badge_word(h) if jobs else String(h._info.text)
		t.check(txt.contains(lines[k]) and not txt.contains("government-run"), "%s, %s panel: '%s'" % [tag, k, txt])
	if jobs:
		m.select_building(ids.public)
		t.check(ju._badge_word(h).begins_with("Public"), "%s, public badge: '%s'" % [tag, ju._badge_word(h)])
	m.free()

func scene_test_owner_panel_controls_jobs(t) -> void:
	_controls(t, true)

func scene_test_owner_panel_controls_no_jobs(t) -> void:
	_controls(t, false)

## A chartered town: the company's real name, its staff and pay as the Businesses page has them, and the name of a closed
## one only while it is certain.
func scene_test_owner_panel_company_name(t) -> void:
	var m = JobsUi.new()._new_main(t, true, true)
	HostColony.jobs_new_worlds = true
	var s = CitCharter._town(CitCharter.SEED)
	HostColony.jobs_new_worlds = false
	m._attach(s)
	var c = s.colony
	t.check(Charter.hall_done(c) or TC._hall(s) != 0, "a Town Hall")     # the start town may come with one
	TC._send(s, CE.charter(s.tick))
	t.check(c.econ != null, "chartered")
	if c.econ == null:
		m.free()
		return
	var firms = c.econ.firms
	var fid := -1
	for i in c.econ.snapshot().get("firms", {}).get("fid", []):
		if firms.site(int(i)) < 0 or c.econ_building_at(firms.site(int(i))) != null:
			fid = int(i)
			break
	t.check(fid >= 0, "the charter founded a company")
	if fid < 0:
		m.free()
		return
	var id := _econ(s, "farm", DE.ACC_FIRM + fid)
	t.check(id > 0, "its farm")
	if id <= 0:
		m.free()
		return
	var b = c.building(id)
	firms.cell[fid] = _cell(b)           # set up by hand: that farm is where it works
	for k in DE.CLS_COUNT:               # and 3 of its 5 posts are filled
		firms.want_c[fid * DE.CLS_COUNT + k] = 0
		firms.workers_c[fid * DE.CLS_COUNT + k] = 0
	firms.want_c[fid * DE.CLS_COUNT] = 5
	firms.workers_c[fid * DE.CLS_COUNT] = 3
	c.econ._snap_dirty = true
	var snap: Dictionary = c.econ.snapshot()
	var name_ := EconUi.firm_name(snap, fid)
	var h = m.hud_colony
	m.select_building(id)
	var bw: String = JobsUi.new()._badge_word(h)
	t.check(name_ != "" and bw == "Company: %s. It hires its own staff." % name_, "badge: '%s'" % bw)
	var staff := "Staff 3 of 5 posts. Pay: %s a day each." % EconUi.money(snap, EconUi.firm_col(snap, fid, "wage"))
	t.check(String(h._info.text).contains(staff), "its staff and pay: '%s' has '%s'" % [h._info.text, staff])
	c.econ_abandon(_cell(b), 0)
	firms.status[fid] = DE.FS_LIQUIDATING
	c.econ._snap_dirty = true
	var closed := "Closed company: %s. You can remove it, with no refund." % name_
	t.check(OwnershipView.own_line(s, b) == closed, "closing: '%s'" % OwnershipView.own_line(s, b))
	b.ab = int(b.ab) - 5                 # closed days ago: its number may be another company's by now
	t.check(OwnershipView.own_line(s, b) == CLOSED_NO_NAME, "closed long ago: '%s'" % OwnershipView.own_line(s, b))
	m.free()
