extends SceneTree
## Lane notable: the People screen's "Notable people" side, driven in the running game with real key and mouse events
## in the Developed city (2,100 citizens, exchange open), at each resolution. Checks that the words on the screen are
## the sim's own, then that a notable who dies moves to "Others and former" with the death in the story.
## Prints "NOTQA PASS|FAIL <what>", "NOTQA SHOT <png>", "NOTQA WHO <name>: <title>", "NOTQA SUMMARY pass=.. fail=.. errors=..".
## Cloud: tools/qa/cloud_notables_qa.sh.

const Defs = preload("res://sim/defs.gd")
const DevBuild = preload("res://game/dev_build.gd")
const EUI = preload("res://ui/econ/econ_ui.gd")
const DE = preload("res://sim/econ/defs_econ.gd")
const SEED := 424242

class Errs extends Logger:
	var count := 0
	func _log_error(_f: String, file: String, line: int, code: String, why: String, _e: bool, kind: int,
			_bt: Array[ScriptBacktrace]) -> void:
		if kind == ERROR_TYPE_ERROR or kind == ERROR_TYPE_SCRIPT:
			count += 1
			print("NOTQA error: %s:%d: %s" % [file, line, why if why != "" else code])

var main
var s
var out := "shots"
var tag := "x"
var passed := 0
var failed := 0
var _errs := Errs.new()

func _initialize() -> void:
	OS.add_logger(_errs)
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			out = a.substr(6)
		elif a.begins_with("--tag="):
			tag = a.substr(6)
	DirAccess.make_dir_recursive_absolute(out)
	DevBuild.force_dev_starts = true
	main = load("res://main.tscn").instantiate()
	root.add_child(main)
	_run()

func check(ok: bool, what: String) -> void:
	if ok:
		passed += 1
	else:
		failed += 1
	print("NOTQA %s %s" % ["PASS" if ok else "FAIL", what])

func _frames(n: int) -> void:
	for i in n:
		await process_frame

func _shot(name: String) -> void:
	await _frames(20)
	var p := out.path_join("notables_%s_%s.png" % [name, tag])
	root.get_texture().get_image().save_png(p)
	print("NOTQA SHOT %s" % p)

func click(c: Control) -> void:
	var at: Vector2 = c.get_global_transform_with_canvas() * (c.size * 0.5)
	var mv := InputEventMouseMotion.new()
	mv.position = at
	mv.global_position = at
	root.push_input(mv, true)
	await process_frame
	for down in [true, false]:
		var e := InputEventMouseButton.new()
		e.button_index = MOUSE_BUTTON_LEFT
		e.pressed = down
		e.position = at
		e.global_position = at
		root.push_input(e, true)
		await process_frame
	await _frames(3)

func key(k: Key) -> void:
	for down in [true, false]:
		var e := InputEventKey.new()
		e.keycode = k
		e.physical_keycode = k
		e.pressed = down
		root.push_input(e, true)
		await process_frame
	await _frames(5)

## Steps the sim n ticks, the game held paused between.
func ff(n: int) -> void:
	for i in n:
		s.paused = false
		s.step()
		s.paused = true
		if i % 100 == 99:
			await process_frame

func _same(page, n, r: Dictionary, what: String) -> void:
	var cur := {"currency": {"symbol": n.econ().currency.symbol()}}
	check(page.name_label.text == n.name_of(r) and page.title_label.text == n.title_of(r),
		"%s: name and title '%s', '%s'" % [what, page.name_label.text, page.title_label.text])
	check(page.worth_label.text.contains(EUI.money_short(cur, int(r.w))), "%s: '%s'" % [what, page.worth_label.text])
	var st: Array = n.story(r)
	check(page.story_box.get_child_count() == st.size(), "%s: %d story lines" % [what, st.size()])
	for i in mini(st.size(), page.story_box.get_child_count()):
		var t: String = page.story_box.get_child(i).text
		check(t.ends_with(String(st[i][1])), "%s: story '%s'" % [what, t])

func _run() -> void:
	await _frames(60)
	var meta: Dictionary = main.world_store.create_world("Notables", SEED, Defs.Difficulty.CHILL, "")
	meta["dev_start"] = "city"
	main.world_store.save_meta(meta)
	var err: String = main._land_new_world(String(meta.id))
	if main.title != null:
		main.title.visible = false
	s = main.sim
	s.paused = true
	var c = s.colony
	var n = c.econ.notables
	print("NOTQA city err='%s' agents=%d recs=%d" % [err, c.agents.size(), n.recs.size()])
	main.mouse_override = Vector2(-4000, -4000)
	for _d in 3:
		await ff(DE.HOURS_PER_DAY * DE.HOUR_TICKS)
		if n.recs.size() > 0:
			break
	for r in n.live():
		print("NOTQA WHO %s: %s, family %d, worth %d, since day %d" % [n.name_of(r), n.title_of(r), int(r.cr), int(r.w), int(r.d)])
	_recs(c, n)
	check(n.live().size() > 0 and int(n.live()[0].w) > 0, "the first one's family has a worth")
	check(n.live().size() >= 3, "%d people are known by name" % n.live().size())
	if n.live().is_empty():
		_finish()
		return
	await key(KEY_4)
	var ppl = main.cit_ui.people
	check(ppl.is_open(), "key 4 opens People")
	await _shot("1_families")
	await click(ppl.side_btns["notables"])
	var page = ppl.notables
	check(ppl.side == "notables" and page.list_box.is_visible_in_tree() and not ppl.list_box.is_visible_in_tree(), "the Notable people button shows the list")
	check(page.rows.size() == n.recs.size(), "%d rows for %d records" % [page.rows.size(), n.recs.size()])
	_same(page, n, n.live()[0], "first")
	await _shot("2_first")
	var last: Dictionary = n.live()[mini(2, n.live().size() - 1)]
	await click(page.rows[int(last.id)])
	_same(page, n, last, "clicked")
	await _shot("3_clicked")
	# Two quarters on: the worth line is drawn.
	await ff(2 * DE.QUARTER_DAYS * DE.HOURS_PER_DAY * DE.HOUR_TICKS)
	await _frames(40)
	_recs(c, n)
	var top: Dictionary = n.live()[0]
	await click(page.rows[int(top.id)])
	check((top.ws as Array).size() >= 2 and page.chart.visible, "worth line of %d samples" % (top.ws as Array).size())
	_same(page, n, top, "two quarters on")
	await _shot("4_worth")
	# The first one dies: they stay, under "Before them", with their death in the story.
	var a = c.agent(int(top.id))
	check(a != null, "%s is a colonist" % n.name_of(top))
	if a != null:
		await _hover(a, n, top)
		c._kill(a, "old age")
		await ff(DE.HOURS_PER_DAY * DE.HOUR_TICKS)
		await _frames(40)
		check(int(top.st) == n.St.DEAD and page.rows.has(int(top.id)), "stays on the list after death")
		var b: Button = page.rows.get(int(top.id))
		if b != null:
			(page._list as ScrollContainer).ensure_control_visible(b)
			await _frames(3)
			await click(b)
			_same(page, n, top, "dead")
			await _shot("6_dead")
	await click(ppl.side_btns["families"])
	check(ppl.list_box.is_visible_in_tree() and ppl.detail.visible and not page.detail.visible, "back to Families")
	_finish()

## Every name so far: when and why, in one line each.
func _recs(c, n) -> void:
	print("NOTQA DAY %d, %d records" % [int(c.econ.h) / DE.HOURS_PER_DAY, n.recs.size()])
	for r in n.recs:
		print("NOTQA REC day %d st %d run %d own %d top %d rich %d firm %d equity %d: %s, %s" % [int(r.d), int(r.st),
			int(r.run), int(r.own), int(r.top), int(r.rich), int(r.fid), c.econ.firms.equity(int(r.fid)), n.name_of(r), n.title_of(r)])

## The tooltip on the map names them.
func _hover(a: Dictionary, n, r: Dictionary) -> void:
	await key(KEY_ESCAPE)
	check(not main.cit_ui.people.is_open(), "Esc closes People")
	var was := {}
	for o in main.selection._col().agents:          # alone on the street: a crowd shares the spot at their door
		was[int(o.id)] = o.inside
		o.inside = true
	a.inside = false
	s.hero_x = int(a.x) + 3 * Defs.SUB
	s.hero_y = int(a.y)
	s.prev_x = s.hero_x
	s.prev_y = s.hero_y
	main._set_zoom(2.0)
	main._reset_view()
	await _frames(10)
	var text: String = main.selection.cit_view.citizen_text(a)
	check(text.begins_with(n.name_of(r) + ": " + n.title_of(r)), "hover text '%s'" % text.get_slice("\n", 0))
	var base: Vector2 = main.sub_to_screen(int(a.x), int(a.y))
	var on := false
	for dy in range(0, 80, 4):
		if main.selection.colonist_at(base - Vector2(0, dy)) == int(a.id):
			main.mouse_override = base - Vector2(0, dy)
			var mo := InputEventMouseMotion.new()    # the pointer itself too, so no panel still counts as hovered
			mo.position = main.mouse_override
			mo.global_position = main.mouse_override
			root.push_input(mo, true)
			on = true
			break
	check(on, "the mouse is on them")
	await _frames(60)
	var cv = main.selection.cit_view
	check(cv.tip_layer.visible and cv.tip_label.text.begins_with(n.name_of(r)), "the label on the map shows '%s'" % cv.tip_label.text.get_slice("\n", 0))
	await _shot("5_hover")
	for o in main.selection._col().agents:
		o.inside = was[int(o.id)]
	main.mouse_override = Vector2(-4000, -4000)
	await key(KEY_4)

func _finish() -> void:
	print("NOTQA SUMMARY res=%s pass=%d fail=%d errors=%d" % [tag, passed, failed, _errs.count])
	quit(0 if failed == 0 and _errs.count == 0 else 1)
