extends SceneTree
## Lane level-nums, a look at the changed words in the real panels (needs a display; cloud: xvfb + opengl3):
##   <godot> --path . --rendering-driver opengl3 -s tools/qa/level_nums_shots.gd -- --out=DIR
## For 1280x720 and 1920x1080: the storage window of a level 3, 4 and 5 store, the building rules of a level 1 and a
## level 4 sawmill side by side, and a family living in and owning level 3 to 5 homes. Prints "LNSHOTS DONE shots=N".

const GameTheme = preload("res://ui/game_theme.gd")
const StorageScreen = preload("res://ui/storage_screen.gd")
const PeopleScreen = preload("res://ui/people_screen.gd")
const AutoPanel = preload("res://ui/automation_panel.gd")
const Levels = preload("res://sim/levels.gd")
const UiApi = preload("res://sim/citizens/ui_api.gd")

var out_dir := "user://level_nums"
var n := 0

func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			out_dir = a.substr(6)
	DirAccess.make_dir_recursive_absolute(out_dir)
	_run.call_deferred()

func _run() -> void:
	var src = load("res://tests/test_level_nums.gd")
	if src == null or not src.can_instantiate():
		print("LNSHOTS FAIL test_level_nums.gd does not load")
		quit(1)
		return
	var lib = src.new()
	var s = lib._town()[0]
	var c = s.colony
	c.tech.unlock_all()
	var stores := []
	for lv in [3, 4, 5]:
		stores.append(lib._grown(s, "warehouse", lv))
	var mills := [lib._grown(s, "sawmill", 1), lib._grown(s, "sawmill", 4)]
	for i in 5:
		s.step()          # the first families form in the first steps
	if UiApi.family_ids(s).is_empty():
		print("LNSHOTS FAIL no families")
		quit(1)
		return
	var fam: int = UiApi.family_ids(s)[0]
	for lv in [5, 3, 4]:
		var h = lib._grown(s, "stone_house", lv)
		if h != null:
			c.cit._set_owner(int(h.id), fam)
			c.cit.hh.home[fam] = int(h.id)
	var bg := ColorRect.new()
	bg.color = Color("#4a8a46")
	bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	root.add_child(bg)
	for sz: Vector2i in [Vector2i(1280, 720), Vector2i(1920, 1080)]:
		root.size = sz
		await _frames(3)
		var st = StorageScreen.new()
		root.add_child(st)
		for b in stores:
			if b == null:
				print("LNSHOTS FAIL no store")
				continue
			st.open(s, int(b.id))
			await _shot("store_l%d_%d" % [Levels.lv(b), sz.y])
			st.close()
		st.queue_free()
		var pp = PeopleScreen.new()
		pp.sim_getter = func(): return s
		root.add_child(pp)
		pp.open()
		pp.select(fam)
		await _shot("family_%d" % sz.y)
		pp.queue_free()
		var layer := CanvasLayer.new()
		root.add_child(layer)
		var row := HBoxContainer.new()
		GameTheme.apply(row)
		row.position = Vector2(24, 24)
		layer.add_child(row)
		for b in mills:
			var p := PanelContainer.new()
			p.theme_type_variation = &"GamePanel"
			row.add_child(p)
			var col := VBoxContainer.new()
			p.add_child(col)
			var head := Label.new()
			head.text = Levels.name_of(b)
			col.add_child(head)
			var ap = AutoPanel.new()
			col.add_child(ap)
			ap.show_building(s, int(b.id))
		await _shot("rules_%d" % sz.y)
		layer.queue_free()
		await _frames(2)
	print("LNSHOTS DONE shots=%d" % n)
	quit(0)

func _frames(k: int) -> void:
	for i in k:
		await process_frame

func _shot(name: String) -> void:
	await _frames(4)
	await RenderingServer.frame_post_draw
	var img: Image = root.get_texture().get_image()
	img.save_png(out_dir.path_join(name + ".png"))
	n += 1
	print("LNSHOT %s %s" % [name, img.get_size()])
