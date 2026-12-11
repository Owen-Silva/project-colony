extends SceneTree
## Lane v021-J4: screenshots of the jobs and housing UI (cloud: tools/qa/cloud_jobs_ui.sh).
##   godot --path . --resolution 1280x720 -s tools/qa/jobs_ui_shots.gd --no-title --seed=424242 -- --out=qa_out --tag=1280x720 [--jobs=off]
## Citizens on, wage jobs on from the first tick (HostColony.jobs_new_worlds), ~4 game minutes run. Then, set
## directly because organic hiring is 0 until the jobs balance lane lands: Writing + Medicine researched (Higher
## learning stays locked), a public school (2 teachers, children seated) and clinic (1 nurse), a family's private
## farm with a member at work, a hired hand from another family and one open job, a public farm, and a family's
## spare houses on the market (one for sale, one for rent with a tenant). Shoots: the HUD people chip (whole + 2x),
## private and public building panels side by side, school, clinic, the listed houses, People with the hired
## member's family, the Overview (Families card), the Build dock, the Tech screen and the title's Create form.
## `--jobs=off`: the same world with wage jobs off: the HUD and a public / private building panel as before.
## Prints "JOBSUI SHOT <png> <size>" per shot, "JOBSUI <facts>" lines and "JOBSUI SHOTS errors: N".

const Sim = preload("res://sim/sim.gd")
const Defs = preload("res://sim/defs.gd")
const DC = preload("res://sim/citizens/defs_cit.gd")
const UiApi = preload("res://sim/citizens/ui_api.gd")
const HostColony = preload("res://sim/citizens/host_colony.gd")
const PeopleScreen = preload("res://ui/people_screen.gd")   # lane v021-uipolish: the card's Work row (pupil fix)

class Errs extends Logger:
	var count := 0
	var audio := 0                       # the sound files: no .godot import on a fresh cloud checkout (not the game's)
	func _log_error(_f: String, file: String, line: int, code: String, why: String, _e: bool, kind: int,
			_bt: Array[ScriptBacktrace]) -> void:
		if kind == ERROR_TYPE_ERROR or kind == ERROR_TYPE_SCRIPT:
			if (why + code).contains("res://game/audio/") or (why + code).contains(".ogg"):
				audio += 1
				return
			count += 1
			print("JOBSUI SHOTS error: %s:%d: %s" % [file, line, why if why != "" else code])

var main
var out := "qa_out"
var tag := "x"
var jobs := true
var _t := 0.0
var _step := 0
var _ran := 0
var _errs := Errs.new()
var _pf := 0           # the family's private farm
var _pub := 0          # a public farm
var _school := 0
var _clinic := 0
var _sale := 0         # a spare house for sale
var _rent := 0         # a spare house let to a tenant
var _tenant := 0
var _kid_fams := {}                  # families with a child seated at the school by the set-up
var _hired := 0        # the hired hand (another family's adult)
var _priv_img: Image

func _initialize() -> void:
	OS.add_logger(_errs)
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			out = a.substr(6)
		elif a.begins_with("--tag="):
			tag = a.substr(6)
		elif a == "--jobs=off":
			jobs = false
	DirAccess.make_dir_recursive_absolute(out)
	Sim.citizens_new_worlds = true
	HostColony.jobs_new_worlds = jobs
	main = load("res://main.tscn").instantiate()
	root.add_child(main)

func _name(n: String) -> String:
	return out.path_join("jobsui_%s%s_%s.png" % ["" if jobs else "off_", n, tag])

func _shot(n: String) -> void:
	var img: Image = root.get_texture().get_image()
	img.save_png(_name(n))
	print("JOBSUI SHOT %s %s" % [_name(n), img.get_size()])

func _region(r: Rect2) -> Image:
	var img: Image = root.get_texture().get_image()
	var ri := Rect2i(r.grow(6)).intersection(Rect2i(Vector2i.ZERO, img.get_size()))
	if ri.size.x <= 0 or ri.size.y <= 0:
		return null
	return img.get_region(ri)

## A 2x nearest crop of the frame, for reading chips and small words.
func _crop(n: String, r: Rect2, zoom := 2) -> void:
	var sub := _region(r)
	if sub == null:
		print("JOBSUI crop %s empty (%s)" % [n, r])
		return
	sub.resize(sub.get_width() * zoom, sub.get_height() * zoom, Image.INTERPOLATE_NEAREST)
	sub.save_png(_name(n))
	print("JOBSUI SHOT %s %s" % [_name(n), sub.get_size()])

## Two panel crops side by side (left = a, right = b), 1:1.
func _pair(n: String, a: Image, b: Image) -> void:
	if a == null or b == null:
		print("JOBSUI pair %s missing a side" % n)
		return
	if b.get_format() != a.get_format():
		b.convert(a.get_format())
	var gap := 16
	var o := Image.create(a.get_width() + gap + b.get_width(), maxi(a.get_height(), b.get_height()), false, a.get_format())
	o.fill(Color(0.08, 0.09, 0.1))
	o.blit_rect(a, Rect2i(Vector2i.ZERO, a.get_size()), Vector2i.ZERO)
	o.blit_rect(b, Rect2i(Vector2i.ZERO, b.get_size()), Vector2i(a.get_width() + gap, 0))
	o.save_png(_name(n))
	print("JOBSUI SHOT %s %s" % [_name(n), o.get_size()])

func _fast(ticks: int) -> void:
	for i in ticks:
		main.sim.step()

func _hud():
	return main.hud_colony

func _panel_rect() -> Rect2:
	return (_hud().panel as Control).get_global_rect()

## A finished building of `kind` in a ring round the hero, owned by family `owner` (0 = public). 0 = no site.
func _place(kind: String, owner := 0) -> int:
	var s = main.sim
	var h: Vector2i = s.hero_tile()
	for r in range(4, 18):
		for dy in range(-r, r + 1):
			for dx in [-r, r]:
				var p := Vector2i(posmod(h.x + dx, Defs.WORLD_W), h.y + dy)
				if s.colony.placement_error(kind, p.x, p.y) == "":
					var id: int = s.colony.place_for(kind, p.x, p.y, owner)
					if id > 0:
						s.colony.debug_complete(id)
					return id
	return 0

func _goto(bid: int) -> void:
	var s = main.sim
	var b: Dictionary = s.colony.building(bid)
	if b.is_empty():
		return
	if main.command != null and main.command.active:
		main.command.leave(true)
	s.hero_x = posmod(int(b.x) + 4, Defs.WORLD_W) * Defs.SUB + Defs.SUB / 2
	s.hero_y = (int(b.y) - 1) * Defs.SUB + Defs.SUB / 2
	s.prev_x = s.hero_x
	s.prev_y = s.hero_y
	main._set_zoom(2.0)
	main._reset_view()

func _select(bid: int) -> void:
	main.select_building(bid)
	_hud()._people_next = 0

func _one(t: String) -> String:
	return t.replace("\n", " | ")

## Families with landed adults: hid -> [adult ids] (ascending ids).
func _adults() -> Dictionary:
	var out_d := {}
	for a in main.sim.colony.agents:
		if a == null or int(a.get("hh", 0)) == 0 or int(a.get("ls", 0)) != 0:
			continue
		var hid := int(a.hh)
		if not out_d.has(hid):
			out_d[hid] = []
		out_d[hid].append(int(a.id))
	return out_d

## Set directly: one open job at bid (re-made before the private panel shot: someone may take it meanwhile).
func _open_job(bid: int, wage: int) -> void:
	var c = UiApi.cit(main.sim)
	var j = c.jobs
	if bid <= 0 or j.opening_index(bid) >= 0:
		return
	var at: int = j.op_bid.bsearch(bid)
	j.op_bid.insert(at, bid)
	j.op_wage.insert(at, wage)
	j.op_day.insert(at, int(c.host.cit_day()))
	j.op_skill.insert(at, DC.skill_of_kind(String(main.sim.colony.building(bid).kind)))

## Set directly (the sim is paused for the panel shots): n free adults work at school / clinic bid, so its crew rows
## and its staff count (Schools.staff, normally counted at sunrise) agree.
func _staff(bid: int, n: int) -> void:
	var s = main.sim
	var c = UiApi.cit(s)
	var b: Dictionary = s.colony.building(bid)
	if b.is_empty():
		return
	var got := 0
	for pass_crew in [true, false]:       # the works crew first: they staff public buildings (jobs plan, QA F3)
		for a in s.colony.agents:
			if got >= n:
				break
			if a == null or int(a.get("hh", 0)) == 0 or int(a.get("ls", 0)) != 0 or int(a.id) == _hired \
					or int(a.get("b", 0)) == _pf or int(a.get("b", 0)) == _school or int(a.get("b", 0)) == bid \
					or c.jobs.employer(int(a.id)) > 0 or (int(a.get("gov", 0)) == 1) != pass_crew:
				continue
			a.b = bid
			got += 1
	b.workers = got
	var i: int = c.schools._row(bid)
	if i >= 0:
		c.schools.staff[i] = got
	print("JOBSUI staffed building %d with %d" % [bid, got])

## First adult in ids not in the works crew (else the first): the crew stay free to staff school and clinic, as the
## jobs plan has them staff public buildings (QA F3).
func _non_crew(ids: Array) -> int:
	for id in ids:
		var a = main.sim.colony.agent(int(id))
		if a != null and int(a.get("gov", 0)) != 1:
			return int(id)
	return int(ids[0])

## The direct jobs-on set-up (see the header).
func _setup() -> void:
	var s = main.sim
	var c = UiApi.cit(s)
	var day := int(c.host.cit_day())
	s.colony.tech.unlock("writing")
	s.colony.tech.unlock("medicine")
	_school = _place("school")
	_clinic = _place("clinic")
	_pub = _place("farm")
	var sc = c.schools
	for pair in [[_school, "school", 2], [_clinic, "clinic", 1]]:
		var bid: int = pair[0]
		if bid <= 0 or sc == null:
			continue
		if sc._row(bid) < 0:
			sc.on_building_done(c, bid, pair[1])
		var i: int = sc._row(bid)
		if i >= 0:
			sc.staff[i] = pair[2]                     # set directly: staff at the last sunrise
	if _school > 0 and sc != null and sc._row(_school) >= 0:
		var i: int = sc._row(_school)
		var n := 0
		for a in s.colony.agents:
			if a != null and int(a.get("ls", 0)) == 1 and int(a.get("hh", 0)) != 0 and sc.seat_of(int(a.id)) <= 0 \
					and sc.free_units(_school) > 0 and n < 6:
				sc._seat(c, int(a.id), i, DC.CRED_SCHOOL, true, day)
				_kid_fams[int(a.hh)] = true
				n += 1
		print("JOBSUI seated %d children at the school" % n)
	var fams := _adults()
	var hids: Array = fams.keys()
	hids.sort()
	print("JOBSUI families with adults: %d" % hids.size())
	if hids.size() >= 2:
		var owner: int = hids[0]
		_pf = _place("farm", owner)
		if _pf > 0:
			var mem: int = _non_crew(fams[owner])
			s.colony.agent(mem).b = _pf                # set directly: a family member works their farm
			s.colony.building(_pf).workers = 1
			var hf: int = hids[1]                      # the hand's family: one with a child at school if any (the card)
			for k in range(1, hids.size()):
				if _kid_fams.has(int(hids[k])):
					hf = hids[k]
					break
			_hired = _non_crew(fams[hf])
			c.jobs.hire(c, _hired, _pf, 7, day)        # set directly: a hand from another family, 7 meals a day
			_open_job(_pf, 6)
	if hids.size() >= 3:
		var lord: int = hids[2]
		var hs = c.hh.hs()
		_sale = _place_house(lord)
		if _sale > 0 and not hs.claim_spare(c, lord, _sale, 1):     # Housing.Mode.SALE
			print("JOBSUI the sale house %d was refused" % _sale)
		_rent = _place_house(lord)
		if _rent > 0 and not hs.claim_spare(c, lord, _rent, 2):     # Housing.Mode.RENT
			print("JOBSUI the rent house %d was refused" % _rent)
		_tenant = hids[1]
	print("JOBSUI setup: school %d, clinic %d, public farm %d, private farm %d (hire %d), houses %d / %d" % [
		_school, _clinic, _pub, _pf, _hired, _sale, _rent])

func _place_house(hid: int) -> int:
	for kind in ["house", "stone_house", "shelter"]:
		var b := _place(kind, 0)            # public while it finishes (an owned home's family moves in on done)
		if b > 0:
			UiApi.cit(main.sim)._set_owner(b, hid)
			return b
	return 0

## The tenant is set directly for the shot and cleared after (the registry's rent day never runs in between).
func _let(on: bool) -> void:
	var hs = UiApi.cit(main.sim).hh.housing
	if hs == null or _rent <= 0:
		return
	var i: int = hs._find(_rent)
	if i >= 0:
		hs.tenant[i] = _tenant if on else 0

func _panel_facts(what: String) -> void:
	var h = _hud()
	var crew = h.crew
	print("JOBSUI %s: badge '%s', rules %s, add %s, info '%s'" % [what,
		String(h._badge.get_node("Word").text) if h._badge != null and h._badge.visible else "",
		h.auto.visible, crew != null and crew.add_button.visible, _one(h._info.text)])

func _process(d: float) -> bool:
	_t += d
	var s = main.sim
	var h = _hud()
	if _step == 0 and _t > 3.0:
		if not UiApi.on(s):
			print("JOBSUI SHOTS errors: %d (citizens are off in this world)" % (_errs.count + 1))
			return true
		_fast(1200)                         # ~4 game minutes in 6 frames (no long frame)
		_ran += 1
		if _ran >= 6:
			print("JOBSUI jobs %s; families %d, people %d, day %d" % [UiApi.jobs_on(s), UiApi.family_ids(s).size(),
				UiApi.people(s), int(s.day)])
			main.cit_ui.sync()
			if jobs:
				_setup()
			else:
				_pub = _place("farm")
				var fams := _adults()
				if not fams.is_empty():
					var k: Array = fams.keys()
					k.sort()
					_pf = _place("farm", int(k[0]))
			h._people_next = 0
			_step = 1
			_t = 0.0
	elif _step == 1 and _t > 1.5:
		print("JOBSUI chip '%s' parts %s sim %s" % [h.res_label.text, str(h.people), str(UiApi.people_parts(s))])
		print("JOBSUI chip tip '%s'" % _one(h.res_label.tooltip_text))
		_shot("01_hud")
		_crop("01_hud_chip", (h.res_label as Control).get_global_rect())
		s.paused = true                     # the panels below show the set-up as made (nobody takes the opening meanwhile)
		if jobs:
			_open_job(_pf, 6)
		if _pf > 0:
			_goto(_pf)
			_select(_pf)
		_step = 2
		_t = 0.0
	elif _step == 2 and _t > 1.2:
		_panel_facts("private")
		if jobs and _hired > 0:
			var tail = h.panel.find_child("CrewSkill_%d" % _hired, true, false)
			var op = h.panel.find_child("CrewOpening", true, false)
			print("JOBSUI hire row '%s', opening '%s'" % [String(tail.text) if tail != null else "", String(op.text) if op != null else ""])
		_shot("02_panel_private")
		_priv_img = _region(_panel_rect())
		if _pub > 0:
			_goto(_pub)
			_select(_pub)
		_step = 3
		_t = 0.0
	elif _step == 3 and _t > 1.2:
		_panel_facts("public")
		_shot("03_panel_public")
		_pair("04_panels_private_public", _priv_img, _region(_panel_rect()))
		if not jobs:
			main.deselect()
			_step = 99
			_t = 0.0
			return false
		if _school > 0:
			_staff(_school, 2)
			_goto(_school)
			_select(_school)
		_step = 4
		_t = 0.0
	elif _step == 4 and _t > 1.2:
		_panel_facts("school")
		_shot("05_school")
		_crop("05_school_panel", _panel_rect())
		if _clinic > 0:
			_staff(_clinic, 1)
			_goto(_clinic)
			_select(_clinic)
		_step = 5
		_t = 0.0
	elif _step == 5 and _t > 1.2:
		_panel_facts("clinic")
		_shot("06_clinic")
		_crop("06_clinic_panel", _panel_rect())
		if _sale > 0:
			_goto(_sale)
			_select(_sale)
		_step = 6
		_t = 0.0
	elif _step == 6 and _t > 1.2:
		_panel_facts("house for sale")
		_shot("07_house_sale")
		_crop("07_house_sale_panel", _panel_rect())
		_let(true)
		if _rent > 0:
			_select(_rent)
		_step = 7
		_t = 0.0
	elif _step == 7 and _t > 1.2:
		_panel_facts("house let")
		_crop("08_house_let_panel", _panel_rect())
		_let(false)
		main.deselect()
		var hl := UiApi.houses_listed(s)
		print("JOBSUI houses listed: %d for sale, %d for rent" % [hl.x, hl.y])
		main.cit_ui.people.open()
		if _hired > 0:
			main.cit_ui.people.select(int(s.colony.agent(_hired).hh))
		_step = 8
		_t = 0.0
	elif _step == 8 and _t > 1.2:
		var ps = main.cit_ui.people
		print("JOBSUI people: summary '%s', work '%s'" % [ps.jobs_label.text if ps.jobs_label != null and ps.jobs_label.visible else "",
			_one(PeopleScreen.family_work(s, int(s.colony.agent(_hired).hh))) if _hired > 0 else ""])
		_shot("09_people_family")
		ps.close()
		main.overview.open(s)
		_step = 9
		_t = 0.0
	elif _step == 9 and _t > 1.2:
		var fam = main.overview.find_child("Houses", true, false)
		print("JOBSUI overview houses line '%s'" % (String(fam.text) if fam != null and fam.visible else ""))
		_shot("10_overview")
		main.overview.close()
		main.press_menu(main.menus.slot_of("build"))
		_step = 10
		_t = 0.0
	elif _step == 10 and _t > 1.2:
		var dk = root.find_child("BuildDock", true, false)   # scrolled to the wage-jobs rows (School...)
		var jh = dk.get("_jobs_head") if dk != null else null
		if jh != null and dk.scroll != null and dk.scroll.get_child_count() > 0:
			dk.scroll.scroll_vertical = int((jh as Control).global_position.y - (dk.scroll.get_child(0) as Control).global_position.y) - 4
		print("JOBSUI dock jobs head '%s'" % (String(jh.text) if jh != null else ""))
		_step = 30
		_t = 0.0
	elif _step == 30 and _t > 0.6:
		_shot("11_build_dock")
		var dock: Control = root.find_child("BuildDock", true, false)
		if dock != null:
			_crop("11_build_dock_zoom", dock.get_global_rect())
		# lane v021-uipolish: a School picked from the dock goes into the hand (fix 25072952)
		if dock != null and jobs:
			print("JOBSUI dock school locked %s" % str(dock.is_locked("school")))
			dock.pick("school")
		main.press_menu(main.menus.slot_of("build"))
		_step = 32
		_t = 0.0
	elif _step == 32 and _t > 0.5:
		var mb = main.menu_bar
		print("JOBSUI hand '%s' recent %s name '%s' recent strip %s" % [main.build_kind, str(main.recent),
			String(mb.item_name.text) if mb != null else "", str(mb.recent_box.visible) if mb != null else "?"])
		if jobs:
			_shot("11b_hand_school")
			if mb != null:
				var vs: Vector2 = root.get_visible_rect().size   # the bottom-centre band: hand name, bar, off-hand strip
				_crop("11b_hand_school_zoom", Rect2(vs.x * 0.2, vs.y * 0.72, vs.x * 0.6, vs.y * 0.28), 1)
			main.stow_hand()
			print("JOBSUI stowed hand '%s' recent %s" % [main.build_kind, str(main.recent)])
		_step = 33
		_t = 0.0
	elif _step == 33 and _t > 0.4:
		if jobs:
			_shot("11c_hand_stowed")
		main.tech_screen.open(s)
		_step = 11
		_t = 0.0
	elif _step == 11 and _t > 1.2:
		main.tech_screen.tree_scroll.scroll_vertical = 1 << 20   # the last row: Writing, Medicine, Higher learning
		_step = 31
		_t = 0.0
	elif _step == 31 and _t > 0.6:
		_shot("12_tech")
		main.tech_screen.close()
		main.title.open()
		main.title.show_page("create")
		main.title.set_citizens(true)
		main.title.set_jobs(true)
		_step = 12
		_t = 0.0
	elif _step == 12 and _t > 1.2:
		var b = main.title.find_child("Jobs", true, false)
		print("JOBSUI title jobs button '%s' visible %s" % [String(b.text) if b != null else "", b != null and b.is_visible_in_tree()])
		_shot("13_title_create")
		_step = 99
		_t = 0.0
	elif _step == 99 and _t > 0.3:
		print("JOBSUI SHOTS errors: %d (audio files not imported on this checkout: %d)" % [_errs.count, _errs.audio])
		return true
	return false
