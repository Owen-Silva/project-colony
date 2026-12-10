extends RefCounted
## Multiplayer button on every home design (MP-UI S2). Each design has `show_multiplayer` (false by default, read
## once when the buttons are built) and `signal multiplayer_pressed`. Default: exactly [Singleplayer, Options, Quit]
## as before. show_multiplayer = true before add_child: [Singleplayer, Multiplayer, Options, Quit], Multiplayer
## emits multiplayer_pressed exactly once, the others keep their own signals, and all four buttons lie inside the
## window without overlapping at 1280x720 and 1920x1080. Uses no user:// paths.

const PixelFont = preload("res://ui/theme/pixel_font.gd")

const DESIGNS := {
	"basic": "res://ui/home/basic_home.tscn",
	"from_orbit": "res://ui/home/designs/from_orbit/design.tscn",
	"landing_day": "res://ui/home/designs/landing_day/design.tscn",
	"night_camp": "res://ui/home/designs/night_camp/design.tscn",
	"storm_ridge": "res://ui/home/designs/storm_ridge/design.tscn",
	"timelapse": "res://ui/home/designs/timelapse/design.tscn",
	"valley_dawn": "res://ui/home/designs/valley_dawn/design.tscn",
}
const OLD := ["Singleplayer", "Options", "Quit"]
const MP := ["Singleplayer", "Multiplayer", "Options", "Quit"]
const SIZES := [Vector2(1280, 720), Vector2(1920, 1080)]

## Containers sort their children deferred; sort the whole tree now (parents first) so rects are final.
static func _sort(n: Node) -> void:
	if n is Container:
		n.notification(Container.NOTIFICATION_SORT_CHILDREN)
	for c in n.get_children():
		_sort(c)

func _spawn(t, path: String, mp: bool) -> Control:
	var d: Control = load(path).instantiate()
	t.check("show_multiplayer" in d and d.show_multiplayer == false, "%s: show_multiplayer exists, false by default" % path)
	if mp:
		d.show_multiplayer = true
	t.root.add_child(d)
	return d

func _buttons(d: Control) -> Array:
	var b = d.get("buttons")
	if b == null:
		b = d.get("_buttons")       # timelapse keeps them in _buttons
	return Array(b) if b != null else []

func _fit(d: Control, sz: Vector2) -> void:
	d.set_anchors_preset(Control.PRESET_TOP_LEFT)
	d.size = sz
	if d.has_method("_rebuild"):
		d._rebuild()
	elif d.has_method("_layout"):
		d._layout()
	_sort(d)

func _press_all(d: Control, bs: Array) -> Array:
	var got := []
	d.singleplayer_pressed.connect(func(): got.append("s"))
	d.multiplayer_pressed.connect(func(): got.append("m"))
	d.options_pressed.connect(func(): got.append("o"))
	d.quit_pressed.connect(func(): got.append("q"))
	for b: Button in bs:
		b.pressed.emit()          # hosted (not standalone): Quit only emits, the runner keeps going
	return got

func _check_default(t, id: String) -> void:
	var d := _spawn(t, DESIGNS[id], false)
	t.check(d.has_signal("multiplayer_pressed"), "%s: has signal multiplayer_pressed" % id)
	var bs := _buttons(d)
	var names := bs.map(func(b): return b.text)
	t.check(names == OLD, "%s default: exactly the old three buttons in order: %s" % [id, str(names)])
	var tree_names := d.find_children("Multiplayer", "Button", true, false)
	t.check(tree_names.is_empty(), "%s default: no Multiplayer button in the tree" % id)
	var got := _press_all(d, bs)
	t.check(got == ["s", "o", "q"], "%s default: buttons emit their old signals: %s" % [id, str(got)])
	d.queue_free()

func _check_mp(t, id: String) -> Control:
	var d := _spawn(t, DESIGNS[id], true)
	var bs := _buttons(d)
	var names := bs.map(func(b): return b.text)
	t.check(names == MP, "%s mp: four buttons, Multiplayer second: %s" % [id, str(names)])
	if bs.size() != 4:
		d.queue_free()
		return null
	var got := _press_all(d, bs)
	t.check(got == ["s", "m", "o", "q"], "%s mp: each button emits its own signal once: %s" % [id, str(got)])
	t.check(got.count("m") == 1, "%s mp: multiplayer_pressed exactly once" % id)
	(bs[1] as Button).pressed.emit()
	t.check(got.count("m") == 2 and got.size() == 5, "%s mp: Multiplayer emits only multiplayer_pressed" % id)
	t.check((bs[1] as Button).focus_mode == Control.FOCUS_ALL, "%s mp: Multiplayer takes keyboard focus" % id)
	for sz: Vector2 in SIZES:
		_fit(d, sz)
		var view := Rect2(Vector2.ZERO, sz)
		var rects := []
		for b: Button in bs:
			var r := b.get_global_rect()
			rects.append(r)
			t.check(r.size.x > 1.0 and r.size.y > 1.0, "%s mp %s: %s has a size: %s" % [id, str(sz), b.text, str(r)])
			t.check(view.encloses(r), "%s mp %s: %s inside the window: %s" % [id, str(sz), b.text, str(r)])
		for i in rects.size():
			for j in range(i + 1, rects.size()):
				t.check(not (rects[i] as Rect2).intersects(rects[j]),
					"%s mp %s: %s and %s do not overlap: %s %s" % [id, str(sz), MP[i], MP[j], str(rects[i]), str(rects[j])])
		# on screen in reading order: centres march down (column) or right (row)
		var down := true
		var right := true
		for i in range(1, rects.size()):
			var a: Vector2 = (rects[i - 1] as Rect2).get_center()
			var c: Vector2 = (rects[i] as Rect2).get_center()
			down = down and c.y > a.y
			right = right and c.x > a.x
		t.check(down or right, "%s mp %s: buttons laid out in order (Multiplayer second on screen)" % [id, str(sz)])
	return d

func scene_test_mp_home_basic(t) -> void:
	_check_default(t, "basic")
	var d := _check_mp(t, "basic")
	if d:
		d.queue_free()

func scene_test_mp_home_from_orbit(t) -> void:
	_check_default(t, "from_orbit")
	var d := _check_mp(t, "from_orbit")
	if d == null:
		return
	for sz: Vector2 in SIZES:
		_fit(d, sz)
		var row: Rect2 = d._button_row.get_global_rect()
		t.check(d._button_row.get_combined_minimum_size().x <= row.size.x + 0.5, "from_orbit mp: four buttons fit the row at %s" % sz)
		t.check(Rect2(Vector2.ZERO, sz).encloses(row) and row.position.y >= d._bar.position.y, "from_orbit mp: row inside the bar at %s" % sz)
	d.queue_free()

func scene_test_mp_home_landing_day(t) -> void:
	_check_default(t, "landing_day")
	var d := _check_mp(t, "landing_day")
	if d == null:
		return
	for sz: Vector2 in SIZES:
		_fit(d, sz)
		var panel: Control = d.get_node("Panel")
		var logo: Control = d.get_node("Logo")
		var pr := Rect2(panel.position, panel.size)
		t.check(Rect2(Vector2.ZERO, sz).encloses(pr), "landing_day mp: panel inside the screen at %s: %s" % [sz, pr])
		t.check(not pr.intersects(Rect2(logo.position, logo.size)), "landing_day mp: logo and panel do not overlap at %s" % sz)
	d.queue_free()

func scene_test_mp_home_night_camp(t) -> void:
	_check_default(t, "night_camp")
	var d := _check_mp(t, "night_camp")
	if d == null:
		return
	t.check(d._plank_specs == d.PLANKS_MP and d.PLANKS.size() == 3, "night_camp mp: the four-plank set")
	for spec: Array in d._plank_specs:
		var w: int = spec[2]
		var body := float(w) - float(d.PLANK_H) * 0.5 - 3.0
		t.check(float(PixelFont.text_width(spec[0]) + 8) <= body, "night_camp mp: '%s' fits its %d px plank" % [spec[0], w])
	for sz: Vector2 in SIZES:
		_fit(d, sz)
		var k: int = d.ui_scale
		var view := Rect2(Vector2.ZERO, sz)
		var note: Sprite2D = d._note
		var note_r := Rect2(note.position * k, Vector2(note.texture.get_size()) * k)
		t.check(view.encloses(note_r), "night_camp mp: note inside at %s: %s" % [sz, note_r])
		var last: Rect2 = (d.buttons[3] as Button).get_global_rect()
		t.check(note_r.position.y >= last.end.y, "night_camp mp: note under the last plank at %s" % sz)
		t.check(note_r.end.y <= float(d._asize.y - 22) * k, "night_camp mp: note above the ground line at %s" % sz)
		var fire_px: Vector2 = d._fire * 2.0 * k
		var right_edge := 0.0
		for b: Button in d.buttons:
			right_edge = maxf(right_edge, b.get_global_rect().end.x)
		t.check(fire_px.x > right_edge, "night_camp mp: campfire right of every plank at %s" % sz)
	d.queue_free()

func scene_test_mp_home_storm_ridge(t) -> void:
	_check_default(t, "storm_ridge")
	var d := _check_mp(t, "storm_ridge")
	if d == null:
		return
	for sz: Vector2 in SIZES:
		_fit(d, sz)
		var col: Rect2 = d._column.get_global_rect()
		t.check(Rect2(Vector2.ZERO, sz).encloses(col), "storm_ridge mp: column inside the screen at %s: %s" % [sz, col])
	d.queue_free()

func scene_test_mp_home_timelapse(t) -> void:
	_check_default(t, "timelapse")
	var d := _check_mp(t, "timelapse")
	if d == null:
		return
	t.check(not d._standalone, "timelapse: hosted design is not standalone")
	var found: Array = d.find_children("*", "Button", true, false)
	t.check(found.map(func(b): return b.text) == MP, "timelapse mp: the tree holds exactly the four buttons")
	d.queue_free()

func scene_test_mp_home_valley_dawn(t) -> void:
	_check_default(t, "valley_dawn")
	var d := _check_mp(t, "valley_dawn")
	if d == null:
		return
	for sz: Vector2 in SIZES:
		_fit(d, sz)
		var col: Rect2 = d._column.get_global_rect()
		var chip: Rect2 = d._chip.get_global_rect()
		t.check(col.position.y >= chip.end.y, "valley_dawn mp: buttons under the planet chip at %s" % sz)
		t.check(col.end.y <= sz.y, "valley_dawn mp: column inside the screen at %s" % sz)
	d.queue_free()
