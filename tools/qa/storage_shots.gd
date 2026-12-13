extends SceneTree
## Lane v022-storage: the storage rent UI, driven through its REAL controls (cloud: tools/qa/cloud_storage_qa.sh).
##   godot --path . --resolution 1280x720 -s tools/qa/storage_shots.gd --no-title -- --out=shots --tag=1280x720
## Citizens and wage jobs on, ~4 game minutes run. Set directly (organic storage needs days of surplus): family A
## owns a finished storage (registered, listed For rent), family B holds 300 stone with no room and rents space in
## A's store. Then, with the sim paused (main's clock still applies queued commands): A's store panel (owner, space,
## rent, renters) and its world sign; a public storage's panel; the REAL "Rent out spare space" button is pressed
## (main's queue -> the sim's cit_store), and the panel, the world sign, the Overview's storage line and the People
## summary are each checked against the sim; the button is pressed again and the listing comes down.
## Prints "STORAGEQA ROW <name> ok|FAIL <detail>", "STORAGEQA SHOT <png>" and
## "STORAGEQA SUMMARY res=<tag> pass=N fail=M errors=E".

const Sim = preload("res://sim/sim.gd")
const Defs = preload("res://sim/defs.gd")
const DC = preload("res://sim/citizens/defs_cit.gd")
const UiApi = preload("res://sim/citizens/ui_api.gd")
const ViewApi = preload("res://sim/citizens/view_api.gd")
const HostColony = preload("res://sim/citizens/host_colony.gd")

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
			print("STORAGEQA error: %s:%d: %s" % [file, line, why if why != "" else code])

var main
var out := "shots"
var tag := "x"
var _t := 0.0
var _step := 0
var _ran := 0
var _errs := Errs.new()
var _pass := 0
var _fail := 0
var _sb := 0           # a public storage (Owen lists it)
var _fb := 0           # family A's own storage
var _fa := 0           # family A (owner)
var _fr := 0           # family B (renter)

func _initialize() -> void:
	OS.add_logger(_errs)
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			out = a.substr(6)
		elif a.begins_with("--tag="):
			tag = a.substr(6)
	DirAccess.make_dir_recursive_absolute(out)
	Sim.citizens_new_worlds = true
	HostColony.jobs_new_worlds = true
	main = load("res://main.tscn").instantiate()
	root.add_child(main)

func _row(n: String, ok: bool, detail := "") -> void:
	if ok:
		_pass += 1
	else:
		_fail += 1
	print("STORAGEQA ROW %s %s %s" % [n, "ok" if ok else "FAIL", detail.replace("\n", " | ")])

func _name(n: String) -> String:
	return out.path_join("storage_%s_%s.png" % [n, tag])

func _shot(n: String) -> void:
	var img: Image = root.get_texture().get_image()
	img.save_png(_name(n))
	print("STORAGEQA SHOT %s %s" % [_name(n), img.get_size()])

## A crop of the frame (zoom x, nearest), for reading panels and small words.
func _crop(n: String, r: Rect2, zoom := 1) -> void:
	var img: Image = root.get_texture().get_image()
	var ri := Rect2i(r.grow(6)).intersection(Rect2i(Vector2i.ZERO, img.get_size()))
	if ri.size.x <= 0 or ri.size.y <= 0:
		print("STORAGEQA crop %s empty (%s)" % [n, r])
		return
	var sub := img.get_region(ri)
	if zoom > 1:
		sub.resize(sub.get_width() * zoom, sub.get_height() * zoom, Image.INTERPOLATE_NEAREST)
	sub.save_png(_name(n))
	print("STORAGEQA SHOT %s %s" % [_name(n), sub.get_size()])

func _fast(ticks: int) -> void:
	for i in ticks:
		main.sim.step()

func _hud():
	return main.hud_colony

func _panel_rect() -> Rect2:
	return (_hud().panel as Control).get_global_rect()

## The middle of the screen round the selected building (the camera centres on the hero, 4 tiles right of it).
func _world_rect() -> Rect2:
	var vs: Vector2 = root.get_visible_rect().size
	return Rect2(vs.x * 0.28, vs.y * 0.22, vs.x * 0.36, vs.y * 0.5)

## A finished building of `kind` in a ring round the hero, owned by family `owner` (0 = public). 0 = no site.
func _place(kind: String, owner := 0) -> int:
	var s = main.sim
	var h: Vector2i = s.hero_tile()
	for r in range(5, 22):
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

## Families with landed adults, ascending ids.
func _families() -> Array:
	var seen := {}
	for a in main.sim.colony.agents:
		if a == null or int(a.get("hh", 0)) == 0 or int(a.get("ls", 0)) != 0:
			continue
		seen[int(a.hh)] = true
	var k: Array = seen.keys()
	k.sort()
	return k

func _sign_on(bid: int) -> bool:
	var cv = main.selection.cit_view
	cv.sync_now()
	var rec = cv._builds.get(bid)
	return rec != null and rec.rsign != null and is_instance_valid(rec.rsign) and (rec.rsign as Sprite2D).visible

## The set-up (see the header): A's listed store, B renting room in it.
func _setup() -> void:
	var s = main.sim
	var c = UiApi.cit(s)
	var fams := _families()
	_sb = _place("storage")
	_row("public_store_placed", _sb > 0, "id %d" % _sb)
	if fams.size() < 2:
		_row("two_families", false, "families %s" % str(fams))
		return
	_fa = int(fams[0])
	for f in fams:                       # the renter needs a home (a family rents near home)
		if int(f) != _fa and int(c.hh.home[int(f)]) != 0:
			_fr = int(f)
			break
	_fb = _place("storage", _fa)
	_row("family_store_placed", _fb > 0, "id %d owner Family %d" % [_fb, int(c.hh.crest[_fa])])
	var st = c.hh.st()
	var ch = c.ch
	ch._c = c
	ch._snapshot(_fa)
	st._register(c, ch, _fa)
	st._owner_listing(c, _fa)
	if not st.listed(_fb):                # A's own goods filled it: give them to the town so room stands spare
		for r in DC.RES:
			c.transfer(_fa, 0, r, c.held(_fa, r))
		st._owner_listing(c, _fa)
	ch._c = null
	_row("family_store_listed", st.has_store(_fb) and st.listed(_fb) and st.owner_of(_fb) == _fa,
		"cap %d free %d rate %d" % [st.cap_of(_fb), st.free_of(c, _fb), st.rate_of(_fb)])
	if _fr > 0:
		var stone := int(Defs.Res.STONE)
		s.colony.stock[stone] += 300
		c.redeposit(_fr, stone, 300)
		ch._c = c
		ch._snapshot(_fr)
		st._rent(c, ch, _fr, int(c.host.cit_day()), int(s.tick))
		ch._c = null
	_row("renter_leases", _fr > 0 and st.leased_by(_fr) > 0 and st.let_of(_fb) > 0,
		"renter Family %d leased %d in store %d (let %d)" % [int(c.hh.crest[_fr]) if _fr > 0 else 0,
		st.leased_by(_fr) if _fr > 0 else 0, _fb, st.let_of(_fb)])
	_row("ledger", c.check_ledger() == "", c.check_ledger())

func _process(d: float) -> bool:
	_t += d
	var s = main.sim
	var h = _hud()
	if _step == 0 and _t > 3.0:
		if not UiApi.on(s) or not UiApi.jobs_on(s):
			_row("citizens_and_jobs_on", false, "citizens %s jobs %s" % [UiApi.on(s), UiApi.jobs_on(s)])
			_step = 99
			return false
		_fast(1200)                         # ~4 game minutes in 6 frames (no long frame)
		_ran += 1
		if _ran >= 6:
			main.cit_ui.sync()
			_setup()
			s.paused = true                 # the panels show the set-up as made; main's clock still applies commands
			_goto(_fb)
			_select(_fb)
			_step = 1
			_t = 0.0
	elif _step == 1 and _t > 1.5:
		var st = s.colony.cit.hh.stores
		var want := UiApi.store_text(s, _fb)
		_row("family_panel_store_lines", want != "" and h._info.text.contains(want), "'%s'" % want)
		_row("family_panel_owner", want.begins_with("Owner: Family %d" % int(s.colony.cit.hh.crest[_fa])), "")
		_row("family_panel_renters", _fr == 0 or want.contains("Family %d (%d units)" % [int(s.colony.cit.hh.crest[_fr]),
			st.leased_by(_fr)]), "")
		_row("family_panel_no_rent_button", not h.rent_store.is_visible_in_tree(), "the button is the town's only")
		_row("family_store_sign", _sign_on(_fb), "For rent sign on Family %d's store" % int(s.colony.cit.hh.crest[_fa]))
		var tip: String = main.selection.cit_view.building_text(s.colony.building(_fb), 0)
		_row("family_store_tooltip", tip.contains(ViewApi.store_rent_line(s, _fb)) and tip.contains("For rent:"), "'%s'" % tip)
		_shot("01_family_store")
		_crop("01_family_store_panel", _panel_rect())
		_crop("01_family_store_world", _world_rect(), 2)
		_goto(_sb)
		_select(_sb)
		_step = 2
		_t = 0.0
	elif _step == 2 and _t > 1.2:
		var btn: Button = h.rent_store
		_row("public_button_shows", btn.is_visible_in_tree(), "")
		_row("public_button_words", btn.text == "Rent out spare space", "'%s'" % btn.text)
		_row("public_not_listed", UiApi.store_text(s, _sb) == "" and not _sign_on(_sb), "")
		_shot("02_public_unlisted")
		_crop("02_public_unlisted_panel", _panel_rect())
		btn.pressed.emit()                  # the REAL control: main's queue -> the sim's cit_store
		_step = 3
		_t = 0.0
	elif _step == 3 and _t > 1.2:
		var c = s.colony.cit
		var st = c.hh.stores
		_row("press_listed_in_sim", st != null and st.listed(_sb), "")
		if st != null and st.listed(_sb):
			var want := UiApi.store_text(s, _sb)
			_row("public_button_words_listed", h.rent_store.text == "Stop renting out spare space", "'%s'" % h.rent_store.text)
			_row("public_panel_lines", h._info.text.contains(want), "'%s'" % want)
			_row("public_owner_town", want.begins_with("Owner: the town"), "")
			_row("public_space_line", want.contains("Space: %d of %d used · %d rented out · %d free" % [st.used_of(c, _sb),
				st.cap_of(_sb), st.let_of(_sb), st.free_of(c, _sb)]), "")
			_row("public_rent_line", want.contains("For rent: %d in goods a day per 100 units" % (st.rate_of(_sb) / 10)), "")
			_row("public_sign", _sign_on(_sb), "")
			var sl := UiApi.stores_listed(s)
			_row("stores_listed_count", sl.x >= 2, "for rent %d, units let %d, rent a day %d" % [sl.x, sl.y, sl.z])
		_shot("03_public_listed")
		_crop("03_public_listed_panel", _panel_rect())
		_crop("03_public_listed_world", _world_rect(), 2)
		main.deselect()
		main.overview.open(s)
		_step = 4
		_t = 0.0
	elif _step == 4 and _t > 1.2:
		var ov = main.overview.find_child("StorageRent", true, false)
		var want := UiApi.storage_line(s)
		_row("overview_storage_line", ov != null and ov.is_visible_in_tree() and String(ov.text) == want and want != "",
			"shown '%s' sim '%s'" % [String(ov.text) if ov != null else "<none>", want])
		_shot("04_overview")
		if ov != null:
			var fam = main.overview.find_child("FamiliesPanel", true, false)
			_crop("04_overview_families", (fam as Control).get_global_rect() if fam != null else (ov as Control).get_global_rect())
		main.overview.close()
		main.cit_ui.people.open()
		_step = 5
		_t = 0.0
	elif _step == 5 and _t > 1.2:
		var ps = main.cit_ui.people
		var shown: String = ps.jobs_label.text if ps.jobs_label != null and ps.jobs_label.is_visible_in_tree() else ""
		_row("people_summary_storage", shown.contains(UiApi.storage_line(s)) and shown == UiApi.jobs_summary(s),
			"'%s'" % shown)
		_shot("05_people")
		ps.close()
		_goto(_sb)
		_select(_sb)
		_step = 6
		_t = 0.0
	elif _step == 6 and _t > 1.2:
		h.rent_store.pressed.emit()         # again: take the listing down
		_step = 7
		_t = 0.0
	elif _step == 7 and _t > 1.2:
		var st = s.colony.cit.hh.stores
		_row("second_press_unlisted", st != null and not st.listed(_sb), "")
		_row("button_words_back", h.rent_store.text == "Rent out spare space", "'%s'" % h.rent_store.text)
		_row("public_sign_down", not _sign_on(_sb), "")
		_row("family_still_listed", st != null and st.listed(_fb), "")
		_crop("06_public_unlisted_again_panel", _panel_rect())
		_step = 99
		_t = 0.0
	elif _step == 99 and _t > 0.3:
		print("STORAGEQA SHOTS errors: %d (audio files not imported on this checkout: %d)" % [_errs.count, _errs.audio])
		print("STORAGEQA SUMMARY res=%s pass=%d fail=%d errors=%d" % [tag, _pass, _fail, _errs.count])
		return true
	return false
