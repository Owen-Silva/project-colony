extends RefCounted
## Lane small-7: small repairs (v0.3.3). Point 2: Save and Delete on the title's world pages say why nothing happened.
## Point 3: the window goes on drawing while another program stands at a world's guard.
## Only user://test_tmp/<pid>/small7/ is touched.

const Defs = preload("res://sim/defs.gd")
const WorldStore = preload("res://game/world_store.gd")
const WorldLock = preload("res://game/world_lock.gd")
const UiPrefs = preload("res://ui/ui_prefs.gd")
const TitleMenu = preload("res://ui/title_menu.gd")
const Rig = preload("res://tests/clicks_rig.gd")
const HELD := "This world is open somewhere else. Close it there first."
const OTHER := 999999999       # "we are another process": the test's own pid is then somebody else's live one

var TMP := "user://test_tmp/%d/small7/" % OS.get_process_id()

func _reset() -> void:
	WorldLock.own_pid = 0
	WorldLock.guard_ms = 5000
	if DirAccess.dir_exists_absolute(TMP):
		WorldStore._remove_tree(TMP)

## [menu, id of a world with a save file, the viewport it is in]
func _menu(t, vp: Vector2i) -> Array:
	_reset()
	DirAccess.make_dir_recursive_absolute(TMP)
	var sv := SubViewport.new()
	sv.size = vp
	t.root.add_child(sv)
	var m = TitleMenu.new()
	m.store = WorldStore.new(TMP + "worlds/")
	var id := String(m.store.create_world("Held", 7, Defs.Difficulty.CHILL, "").id)
	_put(m.store.world_dir(id) + "world.json", "{}")
	var p = UiPrefs.new()
	p.path = TMP + "prefs.cfg"
	m.prefs = p
	sv.add_child(m)
	m.open()
	m.show_page("worlds")
	m.select_world(id)
	return [m, id, sv]

static func _put(path: String, text: String) -> void:
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_string(text)
	f.close()

static func _held(dir: String) -> void:
	_put(WorldLock.path(dir), JSON.stringify({"pid": OS.get_process_id(), "port": 0, "kind": "game",
		"started": int(Time.get_unix_time_from_system()), "exe": ""}))
	WorldLock.own_pid = OTHER

static func _press(m, button: String) -> bool:
	for b in m.find_children(button, "Button", true, false):
		if b.is_visible_in_tree() and not b.disabled:
			b.pressed.emit()
			return true
	return false

static func _files(dir: String) -> Array:
	var out := Array(DirAccess.get_files_at(dir))
	out.sort()
	return out

## The note is up with `text`, and all of it is inside the window.
func _says(t, m, vp: Vector2i, n: String, text: String) -> void:
	var note: Label = m.find_child(n, true, false)
	t.check(note != null and note.is_visible_in_tree() and note.text == text, "%s: %s says '%s', wanted '%s'" % [vp, n, note.text if note != null else "-", text])

func _quiet(t, m, n: String, when: String) -> void:
	var note: Label = m.find_child(n, true, false)
	t.check(note != null and not note.visible, "%s: no old line on the page" % when)

func scene_test_small7_held_world_says_why(t) -> void:
	for vp: Vector2i in [Vector2i(1280, 720), Vector2i(844, 390), Vector2i(393, 852), Vector2i(320, 568)]:
		var r := _menu(t, vp)
		var m = r[0]
		var id: String = r[1]
		var dir: String = m.store.world_dir(id)
		_held(dir)
		var was := _files(dir)
		m.show_page("rename")
		_quiet(t, m, "RenameNote", "opened")
		m._rename_edit.text = "New name"
		t.check(_press(m, "Save"), "%s: Save is there" % vp)
		t.check(m.current_page() == "rename" and m.store.world_meta(id).get("name", "") == "Held", "%s: the name stays" % vp)
		_says(t, m, vp, "RenameNote", HELD)
		_fits(t, m, vp, "RenameNote")
		m.show_page("delete")
		_quiet(t, m, "DeleteNote", "opened")
		t.check(_press(m, "ConfirmDelete"), "%s: Delete is there" % vp)
		t.check(m.current_page() == "delete", "%s: still on the page" % vp)
		t.check(_files(dir) == was, "%s: every file of the open world is there: %s, were %s" % [vp, _files(dir), was])
		_says(t, m, vp, "DeleteNote", HELD)
		_fits(t, m, vp, "DeleteNote")
		# He closes it there: both work, and nothing is said.
		DirAccess.remove_absolute(WorldLock.path(dir))
		WorldLock.own_pid = 0
		m.show_page("rename")
		_quiet(t, m, "RenameNote", "opened again")
		m._rename_edit.text = "  "
		_press(m, "Save")
		t.check(m.current_page() == "rename" and m.store.world_meta(id).get("name", "") == "Held", "%s: no empty name" % vp)
		_says(t, m, vp, "RenameNote", "Type a name first.")
		m._rename_edit.text = "New name"
		_press(m, "Save")
		t.check(m.current_page() == "worlds" and m.store.world_meta(id).get("name", "") == "New name", "%s: renamed" % vp)
		m.select_world(id)
		m.show_page("delete")
		_press(m, "ConfirmDelete")
		t.check(m.current_page() == "worlds" and not DirAccess.dir_exists_absolute(dir), "%s: deleted, folder and all" % vp)
		r[2].free()
		_reset()

func _fits(t, m, vp: Vector2i, n: String) -> void:
	var note: Label = m.find_child(n, true, false)
	if note == null:
		return
	for sc in m.find_children("ThemeScaler", "", true, false):   # (Rig.settle, also for a menu without _process)
		sc._check()
	for i in 3:                    # (a wrapped line knows its height only after it got its width: the engine asks again at idle time)
		for l in m.find_children("*", "Label", true, false):
			l.update_minimum_size()
		Rig._sort(m)
	var box := note.get_global_rect()
	print("SMALL7 %s %s %s" % [vp, n, box])
	t.check(note.size.x > 40 and Rect2(Vector2.ZERO, vp).encloses(box), "%s: %s at %s is not in the window" % [vp, n, box])
	var panel: Control = m._pages[m.current_page()].get_child(0)
	t.check(Rect2(Vector2.ZERO, vp).encloses(panel.get_global_rect()), "%s: the page %s at %s is not in the window" % [vp, m.current_page(), panel.get_global_rect()])
	t.check(panel.size.x <= 520.0 and (vp.x < 536 or panel.size.x == 520.0), "%s: a wide window keeps the page's 520 px: %s" % [vp, panel.size.x])

# --- 3. Somebody who has stalled stands at the world's guard ----------------------------------------------------------

func scene_test_small7_stalled_guard_keeps_drawing(t) -> void:
	for what in ["rename", "delete", "play", "server"]:
		var r := _menu(t, Vector2i(1280, 720))
		var m = r[0]
		var id: String = r[1]
		var dir: String = m.store.world_dir(id)
		var got := []
		m.play_world.connect(func(w): got.append(w))
		m.server_world.connect(func(w): got.append(w))
		DirAccess.make_dir_absolute(dir.path_join(WorldLock.GUARD))
		_put(dir.path_join(WorldLock.GUARD).path_join("%d-1" % OS.get_process_id()), JSON.stringify({"pid": OS.get_process_id(),
			"port": 0, "kind": "game", "started": int(Time.get_unix_time_from_system()), "exe": ""}))
		WorldLock.own_pid = OTHER
		WorldLock.guard_ms = 1500
		m._as_server = what == "server"
		var act: Callable = {"rename": m.rename_selected.bind("New name"), "delete": m.delete_selected, "play": m.play_selected,
			"server": m._emit_host.bind(id)}[what]
		if what in ["rename", "delete"]:
			m.show_page(what)
		var page: String = m.current_page()
		var t0 := Time.get_ticks_msec()
		act.call()
		var ms := Time.get_ticks_msec() - t0
		t.check(ms < 400, "%s: the press took %d ms" % [what, ms])
		var card = m.get("_lock_card")
		var said := ""
		if card != null:
			for l in card.find_children("*", "Label", true, false):
				said += l.text
		t.check(card != null and card.visible and said == "Opening the world...", "%s: the card says '%s'" % [what, said])
		if card != null:
			act.call()                       # a second press and Esc do nothing
			m.back()
			t.check(got.is_empty() and m.current_page() == page and r[2].gui_disable_input, "%s: nothing else happens meanwhile" % what)
			var frames := 0
			var worst := 0
			while m.get("_lock_card") != null and Time.get_ticks_msec() - t0 < 10000:
				var f0 := Time.get_ticks_msec()
				m._process(0.016)
				worst = maxi(worst, Time.get_ticks_msec() - f0)
				frames += 1
				OS.delay_msec(10)
			ms = Time.get_ticks_msec() - t0
			print("SMALL7 guard %s: %d ms, %d frames, the longest %d ms" % [what, ms, frames, worst])
			t.check(ms >= 1000 and ms < 10000 and frames > 30 and worst < 400, "%s: %d ms, %d frames, the longest %d ms" % [what, ms, frames, worst])
			t.check(not r[2].gui_disable_input, "%s: the mouse works again" % what)
		match what:
			"rename":
				t.check(m.store.world_meta(id).get("name", "") == "New name" and m.current_page() == "worlds", "renamed after the wait")
			"delete":
				t.check(not DirAccess.dir_exists_absolute(dir) and m.current_page() == "worlds", "deleted after the wait")
			_:
				t.check(got == [id], "%s: asked for once: %s" % [what, got])
				t.check(WorldLock.read(dir).is_empty() and not DirAccess.dir_exists_absolute(dir.path_join(WorldLock.GUARD)), "%s: no lock of ours and no guard left behind" % what)
		r[2].free()
		_reset()
