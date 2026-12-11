extends SceneTree
## v0.2.1 (lane v021-crew): screenshots of the main menu's home page, one per home design (the default valley_dawn
## first), with one saved world so Continue shows. Checks the "Not meant for children under 13." footer line is on
## screen and clear of every design button, bar strip and Continue (title_menu.gd age_note_clear).
## Needs a real renderer (cloud: xvfb + opengl3, tools/cloud_title_shot.sh). Test only.
##   <godot> --path . --rendering-driver opengl3 --resolution 1920x1080 -s tools/title_shot.gd
## Lines: "TS shot <design> clear=<bool> rect=<age line rect> path=..." per design, last "TS END shots=N unclear=M".

const TitleMenu = preload("res://ui/title_menu.gd")
const WorldStore = preload("res://game/world_store.gd")
const UiPrefs = preload("res://ui/ui_prefs.gd")
const HomeLoader = preload("res://ui/home/home_loader.gd")
const Defs = preload("res://sim/defs.gd")

const OUT := "suite_out/title"
const TMP := "user://title_shot_tmp/"

func _initialize() -> void:
	_run.call_deferred()

func _run() -> void:
	DirAccess.make_dir_recursive_absolute(OUT)
	if DirAccess.dir_exists_absolute(TMP + "worlds/"):
		WorldStore._remove_tree(TMP + "worlds/")
	DirAccess.make_dir_recursive_absolute(TMP)
	DirAccess.remove_absolute(TMP + "prefs.cfg")
	var m = TitleMenu.new()
	m.store = WorldStore.new(TMP + "worlds/")
	var p = UiPrefs.new()
	p.path = TMP + "prefs.cfg"
	m.prefs = p
	root.add_child(m)
	m.open()
	m.store.create_world("Alpha", 11, Defs.Difficulty.CHILL, "Veyra")
	m.show_page("worlds")
	m.show_page("home")
	var ids: Array = HomeLoader.list_designs()
	var first := HomeLoader.resolve("")
	ids.erase(first)
	ids.push_front(first)
	var n := 0
	var bad := 0
	for id in ids:
		m.set_design(id)
		for f in 8:
			await process_frame
		var l: Label = m.find_child("AgeNote", true, false)
		var ok: bool = m.age_note_clear()
		if not ok:
			bad += 1
		var path := "%s/%02d_%s.png" % [OUT, n, id]
		var img: Image = root.get_texture().get_image()
		var err := img.save_png(path)
		print("TS shot %s clear=%s text='%s' rect=%s path=%s err=%d size=%dx%d" % [id, ok, l.text if l else "", Rect2(l.position, l.size) if l else Rect2(), path, err, img.get_width(), img.get_height()])
		n += 1
	print("TS END shots=%d unclear=%d" % [n, bad])
	quit(0 if bad == 0 and n > 0 else 1)
