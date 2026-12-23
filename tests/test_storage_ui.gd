extends RefCounted
## Lane v022-storage (defaults 5, 6): the storage rent UI in the real game. Wage jobs on: a finished public store's
## building panel shows "Rent out spare space"; pressing the REAL button sends cit_store through main's queue, the
## sim lists the store and the panel then shows the town as owner, space used / rented out / free and the rent, all
## matching the registry; the Overview's storage line equals UiApi.storage_line; the world view hangs the "For rent"
## sign on it and its tooltip names the rent. Pressing again unlists it. Wage jobs off: no button, no line, no sign.

const Sim = preload("res://sim/sim.gd")
const Defs = preload("res://sim/defs.gd")
const UiApi = preload("res://sim/citizens/ui_api.gd")
const ViewApi = preload("res://sim/citizens/view_api.gd")
const HostColony = preload("res://sim/citizens/host_colony.gd")

const SCENE_SEED := 4242

func _new_main(t, jobs: bool):
	Sim.citizens_new_worlds = true
	HostColony.jobs_new_worlds = jobs
	var m = load("res://game/main.gd").new()
	m.show_title = false
	m.save_dir = t.tmp_dir + "storageui_saves/"
	m.worlds_dir = t.tmp_dir + "storageui_worlds/"
	t.root.add_child(m)
	m.quick_path = m.save_dir + "quick.json"
	var s = Sim.new()
	s.new_game(SCENE_SEED)
	Sim.citizens_new_worlds = false
	HostColony.jobs_new_worlds = false
	m._attach(s)
	if jobs and not UiApi.jobs_on(m.sim):
		HostColony.jobs_after_load(m.sim, true)
	t.check(UiApi.jobs_on(m.sim) == jobs, "jobs %s as asked" % ("on" if jobs else "off"))
	return m

## A finished public building of `kind` near the hero (0 = no site).
func _building(m, kind: String) -> int:
	var s = m.sim
	var h: Vector2i = s.hero_tile()
	for dx in range(-14, 15):
		for dy in range(-14, 15):
			var p := Vector2i(posmod(h.x + dx, Defs.WORLD_W), h.y + dy)
			if Defs.tile_dist(p, h) >= 3 and s.colony.placement_error(kind, p.x, p.y) == "":
				var id: int = s.colony.place_for(kind, p.x, p.y, 0)
				if id > 0:
					s.colony.debug_complete(id)
				return id
	return 0

func _refresh(m, bid: int) -> void:
	m.select_building(bid)
	m.hud_colony.refresh(m.sim, bid)

func _steps(m, n: int) -> void:
	for i in n:
		m.sim.step()

func scene_test_storage_rent_button(t) -> void:
	var m = _new_main(t, true)
	var s = m.sim
	var h = m.hud_colony
	var sb := _building(m, "storage")
	t.check(sb > 0, "a public storage (%d)" % sb)
	if sb <= 0:
		m.free()
		return
	_refresh(m, sb)
	var btn: Button = h.rent_store
	t.check(btn.is_visible_in_tree(), "the Rent out button shows on a public store")
	t.check(btn.text == "Rent out spare space", "unlisted words ('%s')" % btn.text)
	t.check(UiApi.store_text(s, sb) == "", "not on the registry before the press")
	btn.pressed.emit()                     # the real control: main's queue -> the sim's cit_store
	_steps(m, 2)
	var c = s.colony.cit
	var st = c.hh.stores
	t.check(st != null and st.listed(sb), "the press listed the store in the sim")
	_refresh(m, sb)
	t.check(btn.text == "Stop renting out spare space", "listed words ('%s')" % btn.text)
	var want := UiApi.store_text(s, sb)
	t.check(want.begins_with("Owner: the town"), "town-owned ('%s')" % want)
	t.check(want.contains("Space: %d of %d used · %d rented out · %d free" % [st.used_of(c, sb), st.cap_of(sb),
		st.let_of(sb), st.free_of(c, sb)]), "space line matches the sim ('%s')" % want)
	t.check(want.contains("For rent: %d in goods a day per 100 units" % (st.rate_of(sb) / 10)), "rent line ('%s')" % want)
	t.check(h._info.text.contains(want), "the panel shows the store lines ('%s')" % h._info.text)
	var sl := UiApi.stores_listed(s)
	t.check(sl.x >= 1, "counted for rent (%s)" % str(sl))
	t.check(UiApi.jobs_summary(s).contains(UiApi.storage_line(s)), "People summary carries the storage line")
	m.overview.open(s)
	var ov = m.overview.find_child("StorageRent", true, false)
	var fp = ov.get_parent() if ov != null else null   # the Families card refreshes itself on a frame: none run here
	while fp != null and not fp.has_method("shown_policy"):
		fp = fp.get_parent()
	if fp != null:
		fp.refresh(s)
	t.check(ov != null and ov.is_visible_in_tree() and String(ov.text) == preload("res://ui/families_panel.gd").storage_short(UiApi.storage_line(s)),
		"Overview storage line = sim ('%s')" % (String(ov.text) if ov != null else "<none>"))
	m.overview.close()
	var cv = m.selection.cit_view
	m.colony_view.sim = s               # main._process hands colony_view the sim each frame; none ran here
	m.colony_view.update_sprites(0.0)   # no frames run here: draw the new store as a frame would (cit_view hangs marks on it)
	cv.sync_now()
	var rec = cv._builds.get(sb)
	t.check(ViewApi.stores_for_rent(s).has(sb), "the store has room for rent")
	t.check(rec != null and rec.rsign != null and is_instance_valid(rec.rsign), "the For rent sign hangs on it")
	var b = s.colony.building(sb)
	var tip: String = cv.building_text(b, 0)
	t.check(tip.contains("For rent:"), "tooltip names the rent ('%s')" % tip)
	btn.pressed.emit()
	_steps(m, 2)
	_refresh(m, sb)
	t.check(not st.listed(sb), "the second press unlisted it")
	t.check(btn.text == "Rent out spare space", "words back ('%s')" % btn.text)
	cv.sync_now()
	rec = cv._builds.get(sb)
	t.check(rec == null or rec.rsign == null, "the sign came down")
	m.free()

## Wave 2b: the room for rent is the building's own, at its level and with Big storage, not the kind's level 1 room.
func scene_test_storage_rent_room_follows_the_level(t) -> void:
	var m = _new_main(t, true)
	var s = m.sim
	var c = s.colony
	var sb := _building(m, "storage")
	t.check(sb > 0, "a public storage (%d)" % sb)
	if sb <= 0:
		m.free()
		return
	var b = c.building(sb)
	var room1: int = c.capacity_of(b)
	b["lv"] = 3
	var room3: int = c.capacity_of(b)
	t.check(room3 > room1, "level 3 holds more (%d, %d)" % [room1, room3])
	_refresh(m, sb)
	m.hud_colony.rent_store.pressed.emit()
	_steps(m, 2)
	var st = c.cit.hh.stores
	t.check(st != null and st.listed(sb) and st.cap_of(sb) == room3, "listed with the level 3 room (%d, wanted %d)" % [
		st.cap_of(sb) if st != null else -1, room3])
	if st != null:
		b["lv"] = 4
		c.tech.unlock("big_storage")
		var room4: int = c.capacity_of(b)
		st._daily(c.cit, st.day + 1)
		t.check(room4 > room3 and st.cap_of(sb) == room4, "the next day the level 4 room with Big storage (%d, wanted %d)" % [st.cap_of(sb), room4])
		t.check(UiApi.store_text(s, sb).contains(" of %d used" % room4), "the panel says so ('%s')" % UiApi.store_text(s, sb))
	m.free()

func scene_test_storage_rent_jobs_off(t) -> void:
	var m = _new_main(t, false)
	var s = m.sim
	var sb := _building(m, "storage")
	t.check(sb > 0, "a public storage (%d)" % sb)
	if sb > 0:
		_refresh(m, sb)
		t.check(not m.hud_colony.rent_store.visible, "no Rent out button with jobs off")
		t.check(UiApi.storage_line(s) == "" and UiApi.store_text(s, sb) == "", "no storage text with jobs off")
		t.check(s.colony.cit.hh.stores == null, "no registry made")
	m.free()
