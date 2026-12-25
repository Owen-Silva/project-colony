extends RefCounted
## Lane small-7: small repairs (v0.3.3). Point 2: Save and Delete on the title's world pages say why nothing happened.
## Only user://test_tmp/<pid>/small7/ is touched.

const Defs = preload("res://sim/defs.gd")
const WorldStore = preload("res://game/world_store.gd")
const WorldLock = preload("res://game/world_lock.gd")
const UiPrefs = preload("res://ui/ui_prefs.gd")
const TitleMenu = preload("res://ui/title_menu.gd")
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
		t.check(m.current_page() == "rename" and m.store.world_meta(id).name == "Held", "%s: the name stays" % vp)
		_says(t, m, vp, "RenameNote", TitleMenu.HELD_LINE)
		_fits(t, m, vp, "RenameNote")
		m.show_page("delete")
		_quiet(t, m, "DeleteNote", "opened")
		t.check(_press(m, "ConfirmDelete"), "%s: Delete is there" % vp)
		t.check(m.current_page() == "delete", "%s: still on the page" % vp)
		t.check(_files(dir) == was, "%s: every file of the open world is there: %s, were %s" % [vp, _files(dir), was])
		_says(t, m, vp, "DeleteNote", TitleMenu.HELD_LINE)
		_fits(t, m, vp, "DeleteNote")
		# He closes it there: both work, and nothing is said.
		DirAccess.remove_absolute(WorldLock.path(dir))
		WorldLock.own_pid = 0
		m.show_page("rename")
		_quiet(t, m, "RenameNote", "opened again")
		m._rename_edit.text = "  "
		_press(m, "Save")
		t.check(m.current_page() == "rename" and m.store.world_meta(id).name == "Held", "%s: no empty name" % vp)
		_says(t, m, vp, "RenameNote", "Type a name first.")
		m._rename_edit.text = "New name"
		_press(m, "Save")
		t.check(m.current_page() == "worlds" and m.store.world_meta(id).name == "New name", "%s: renamed" % vp)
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
	for i in 4:                       # containers lay themselves out now, not in the next frame
		m.propagate_notification(Container.NOTIFICATION_SORT_CHILDREN)
	var box := note.get_global_rect()
	print("SMALL7 %s %s %s" % [vp, n, box])
	t.check(note.size.x > 40 and Rect2(Vector2.ZERO, vp).encloses(box), "%s: %s at %s is not in the window" % [vp, n, box])
