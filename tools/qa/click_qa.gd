extends SceneTree
## Lane click-1222: does one real click always do its thing? Drives the running game (main.tscn) with real mouse events
## (qa_lib) and counts the clicks that did nothing or hit something else.
##   first:  the very first open of Build mode in this process, the Transport chip clicked --first=N frames after it.
##   open:   Build mode opened again and again, one category chip clicked 0..20 frames after it is on; then the same
##           with slow frames (--slow ms each, the CI runner's pace).
##   clock:  the pointer rests on a chip (or a row), the clock card above gains or loses its storm line (the dock hangs
##           under it), and the press comes 0..60 frames later.
##   hold:   every button of the screens that refresh while open is pressed, the screen gets new data, and the button
##           must still be the pressed one (then the pointer leaves it, so nothing is really clicked).
##   econ:   a contract's Award pressed, a new snapshot, released: the award must be sent.
##   godot --path . --resolution 1280x720 --rendering-driver opengl3 -s tools/qa/click_qa.gd -- --out=shots [--only=first --first=0]
## Cloud: tools/qa/cloud_click.sh. Lines "CLICKQA <section> ..."; last "CLICKQA SUMMARY clicks=.. missed=.. errors=..".

const Defs = preload("res://sim/defs.gd")
const Sandbox = preload("res://sim/sandbox.gd")
const Charter = preload("res://sim/charter.gd")
const HostColony = preload("res://sim/citizens/host_colony.gd")
const T = preload("res://tests/test_citizens_charter.gd")
const Fake = preload("res://tools/econ_ui_fake.gd")

class Errs extends Logger:
	var count := 0
	func _log_error(_f: String, file: String, line: int, code: String, why: String, _e: bool, kind: int,
			_bt: Array[ScriptBacktrace]) -> void:
		if kind == ERROR_TYPE_ERROR or kind == ERROR_TYPE_SCRIPT:
			count += 1
			print("CLICKQA error: %s:%d: %s" % [file, line, why if why != "" else code])

var main
var s
var qa
var errs := Errs.new()
var out := "shots"
var only := PackedStringArray()
var first := 0
var slow_ms := 80
var slow := false
var tot := {}                 # section -> [clicks, missed]

func _initialize() -> void:
	OS.add_logger(errs)
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="): out = a.substr(6)
		if a.begins_with("--only="): only = a.substr(7).split(",", false)
		if a.begins_with("--first="): first = int(a.substr(8))
		if a.begins_with("--slow="): slow_ms = int(a.substr(7))
	DirAccess.make_dir_recursive_absolute(out)
	process_frame.connect(func():
		if slow: OS.delay_msec(slow_ms))
	main = load("res://main.tscn").instantiate()
	root.add_child(main)
	_run.call_deferred()

func _on(sec: String) -> bool:
	return only.is_empty() or only.has(sec)

func _count(sec: String, ok: bool, what: String) -> void:
	var t: Array = tot.get_or_add(sec, [0, 0])
	t[0] += 1
	if not ok:
		t[1] += 1
		print("CLICKQA MISS %s %s" % [sec, what])

func _run() -> void:
	qa = preload("res://tools/qa/qa_lib.gd").new(self, out)
	qa.main = main
	await qa.frames(30)
	HostColony.jobs_new_worlds = true
	s = T._town(T.SEED)
	HostColony.jobs_new_worlds = false
	var c = s.colony
	if not Charter.hall_done(c):
		c.tech.unlock("civics")
		var hp: Vector2i = Sandbox._spot(s, Charter.KIND, c.home)
		var hid: int = c.place_checked(Charter.KIND, hp.x, hp.y)
		if hid != 0:
			c.debug_complete(hid)
	main._attach(s)
	if main.title != null and main.title.visible:
		main.title.visible = false
	if main.landing_laws != null and main.landing_laws.is_open():
		main.landing_laws.close()
	s.paused = true
	await qa.wait(1.0)
	if _on("first"):
		await _first()
	if _on("open"):
		await _open_sweep("open")
		slow = true
		await _open_sweep("open_slow")
		slow = false
	if _on("clock"):
		await _clock()
	if _on("hold"):
		await _holds()
	if _on("econ"):
		await _award()
	var n := 0
	var m := 0
	for k in tot:
		print("CLICKQA TOTAL %s clicks=%d missed=%d" % [k, tot[k][0], tot[k][1]])
		n += int(tot[k][0])
		m += int(tot[k][1])
	print("CLICKQA SUMMARY clicks=%d missed=%d errors=%d cursor_fallbacks=%d" % [n, m, errs.count, qa.cursor_fallbacks])
	quit(0 if m == 0 and errs.count == 0 else 1)

# --- Build mode -----------------------------------------------------------------------------------------------------

func _dock():
	return main.build_mode.dock

func _scroll() -> ScrollContainer:
	return qa.node("DockScroll", _dock(), false) as ScrollContainer

func _build(on: bool) -> void:
	if main.build_mode.is_active() == on:
		return
	if on:
		await qa.click_menu_slot(1)
	else:
		await qa.tap(KEY_ESCAPE)
	if not await qa.until(func(): return main.build_mode.is_active() == on, 3.0):
		print("CLICKQA note: Build mode did not turn %s" % ("on" if on else "off"))
		if on: main.build_mode.enter()
		else: main.build_mode.leave(true)

func _chips() -> Array:
	var r := []
	for c in _dock()._cat_chips:
		if (_dock()._cat_chips[c] as Control).is_visible_in_tree():
			r.append(String(c))
	return r

## Where a click on chip `c` must leave the list: its heading at the top, or the list at its end.
func _jumped(c: String) -> bool:
	var sc := _scroll()
	var h := qa.node("Heading_" + c, _dock(), false) as Control
	var bar := sc.get_v_scroll_bar()
	return absf(float(sc.scroll_vertical) - minf(h.position.y, bar.max_value - bar.page)) <= 2.0

func _state(c: String) -> String:
	var sc := _scroll()
	var h := qa.node("Heading_" + c, _dock(), false) as Control
	return "scroll %d heading %d end %d dock_y %d card %s hand '%s'" % [sc.scroll_vertical, int(h.position.y),
		int(sc.get_v_scroll_bar().max_value - sc.get_v_scroll_bar().page), int(_dock().position.y), main.build_mode._clock_rect().size, main.build_kind]

## Put the list somewhere the click must move it from.
func _reset_list(c: String) -> void:
	var sc := _scroll()
	main.set_hand("")
	sc.scroll_vertical = 0
	if c == _first_cat():
		sc.scroll_vertical = 400

func _first_cat() -> String:
	for ch in _dock().list.get_children():
		if String(ch.name).begins_with("Heading_"):
			return String(ch.name).substr(8)
	return ""

func _first() -> void:
	await _build(true)
	await qa.frames(first)
	var c := "Transport"
	var chip: Control = _dock()._cat_chips[c]
	var at := "offset %d, before %s" % [first, _state(c)]
	await qa.click(chip)
	await qa.frames(2)
	_count("first", _jumped(c), "%s; after %s" % [at, _state(c)])
	await qa.shot("click_first_%d" % first)
	await _build(false)

func _open_sweep(sec: String) -> void:
	await _build(true)
	await qa.wait(0.6)
	var cats := _chips()
	print("CLICKQA %s chips %s fps %.0f" % [sec, cats, Engine.get_frames_per_second()])
	var i := 0
	for off in 21:
		for j in (cats.size() if sec == "open" else 3):
			var c: String = cats[i % cats.size()] if j < 2 or sec == "open" else "Transport"
			i += 1
			await _reset_list(c)
			await _build(false)
			await qa.frames(2)
			await _build(true)
			await qa.frames(off)
			var was: Vector2 = qa.center_of(_dock()._cat_chips[c])
			await qa.click(_dock()._cat_chips[c])
			await qa.frames(2)
			_count(sec, _jumped(c) and main.build_kind == "", "chip %s offset %d chip moved %s; %s" % [c, off,
				qa.center_of(_dock()._cat_chips[c]) - was, _state(c)])
	await _build(false)

func _storm(on: bool) -> void:
	s.storm_t = 0
	s.storm_next = s.tick + (Defs.STORM_WARN / 2 if on else Defs.STORM_WARN * 4)

func _clock() -> void:
	await _build(true)
	_storm(false)
	await qa.wait(1.2)
	var y0: float = _dock().position.y
	var z0: Vector2 = main.build_mode._clock_rect().size
	await qa.point(Vector2(700, 300))
	_storm(true)
	await qa.wait(1.2)
	print("CLICKQA clock card %s -> %s, dock y %s -> %s" % [z0, main.build_mode._clock_rect().size, y0, _dock().position.y])
	if main.build_mode._clock_rect().size == z0:
		_count("clock_setup", false, "the storm line did not change the card")
	var cats := _chips()
	for on in [false, true]:
		for off in range(0, 61, 4):
			for c in [cats[0], cats[4], cats[-1]]:
				await qa.point(Vector2(700, 300))
				_storm(not on)
				await _reset_list(c)
				await qa.wait(1.1)
				var p: Vector2 = qa.center_of(_dock()._cat_chips[c])
				await qa.point(p)
				_storm(on)
				await qa.frames(off)
				await _press_at(p)
				_count("clock_grow" if on else "clock_shrink", _jumped(c) and main.build_kind == "",
					"chip %s %d frames after the line %s, chip moved %s; %s" % [c, off, "came" if on else "went",
					qa.center_of(_dock()._cat_chips[c]) - p, _state(c)])
				if off == 60 and c == cats[-1]:
					await qa.shot("click_clock_%s_held" % ("grow" if on else "shrink"))
			# a row under the pointer: it must still be there
			await qa.point(Vector2(700, 300))
			_storm(not on)
			main.set_hand("")
			_scroll().scroll_vertical = 0 if off % 8 == 0 else 700
			await qa.wait(1.1)
			var r := _row_mid()
			if r != null:
				var rp: Vector2 = qa.center_of(r)
				await qa.point(rp)
				_storm(on)
				await qa.frames(off)
				_count("clock_row", qa.rect_of(r).has_point(rp) and absf(qa.center_of(r).y - rp.y) <= 1.0, "row %s scroll %d %d frames after the line %s moved %s" % [
					r.name, _scroll().scroll_vertical, off, "came" if on else "went", qa.center_of(r) - rp])
	# and the dock follows the card again once the pointer is away
	await qa.point(Vector2(700, 300))
	_storm(false)
	await qa.wait(1.2)
	_count("clock_after", absf(_dock().position.y - y0) < 1.0, "dock y %s, was %s with the same card" % [_dock().position.y, y0])
	await _build(false)

func _row_mid() -> Control:
	var seen: Rect2 = qa.rect_of(_scroll())
	for ch in _dock().list.get_children():
		if ch is PanelContainer and ch.is_visible_in_tree() and seen.encloses(qa.rect_of(ch)) and qa.rect_of(ch).position.y > seen.position.y + 20:
			return ch
	return null

func _press_at(p: Vector2) -> void:
	qa.button_event(MOUSE_BUTTON_LEFT, true, p)
	await qa.frames(2)
	qa.button_event(MOUSE_BUTTON_LEFT, false, p)
	await qa.frames(4)

# --- Buttons held while their screen refreshes ------------------------------------------------------------------------

func _buttons(n: Node, acc: Array) -> Array:
	if n is BaseButton and (n as BaseButton).is_visible_in_tree() and not (n as BaseButton).disabled and not (n is OptionButton):
		acc.append(n)
	for ch in n.get_children():
		_buttons(ch, acc)
	return acc

## True while the press is still this button's (a toggle draws the opposite of its state then).
func _is_held(b: BaseButton) -> bool:
	var m := b.get_draw_mode()
	var down := m == BaseButton.DRAW_PRESSED or m == BaseButton.DRAW_HOVER_PRESSED
	return down != b.button_pressed if b.toggle_mode else b.is_pressed()

## Press every button of `scope` in turn, let `change` bring new data, wait, look, leave the button, release.
func _hold(sec: String, scope: Node, change: Callable, cap := 60) -> void:
	var paths := []
	for b in _buttons(scope, []):
		paths.append(scope.get_path_to(b))
	var done := 0
	var skipped := 0
	for p in paths:
		if done >= cap:
			break
		var b := scope.get_node_or_null(p) as BaseButton
		if b == null or not b.is_visible_in_tree() or b.disabled:
			skipped += 1
			continue
		var at: Vector2 = qa.center_of(b)
		await qa.point(at)
		await qa.frames(1)
		if root.gui_get_hovered_control() != b:
			skipped += 1            # scrolled out of view or covered
			continue
		var nm := "%s '%s'" % [String(p), b.get("text")]
		qa.button_event(MOUSE_BUTTON_LEFT, true, at)
		await qa.frames(2)
		change.call()
		await qa.wait(0.6)
		var ok := is_instance_valid(b) and b.is_inside_tree() and not b.is_queued_for_deletion() and _is_held(b)
		_count("hold_" + sec, ok, "%s %s" % [nm, "was replaced" if not is_instance_valid(b) or not b.is_inside_tree() else "lost the press (moved %s)" % (qa.center_of(b) - at)])
		done += 1
		await qa.point(Vector2(2, 2))
		qa.button_event(MOUSE_BUTTON_LEFT, false, Vector2(2, 2))
		await qa.wait(0.35)
	print("CLICKQA hold_%s buttons %d pressed %d skipped %d" % [sec, paths.size(), done, skipped])

func _econ_new() -> void:
	main.econ_screen.source.fake = main.econ_screen.source.fake.duplicate(true)

func _run_sim() -> void:
	for i in 40:
		s.paused = false
		s.step()
		s.paused = true

func _holds() -> void:
	var es = main.econ_screen
	es.use_fake(Fake.make("boom"))
	es.open(s)
	await qa.wait(0.6)
	for id in es.pages:
		es.show_page(id)
		await qa.wait(0.4)
		await _hold("econ_" + String(id), es, _econ_new, 40)
	es.close()
	es.source.fake = {}
	# The building panel (crew rows, - / +, priority, Fire): one of each staffed kind.
	var seen := {}
	for b in s.colony.buildings:
		if not b.done or seen.has(b.kind) or int(Defs.bdef(b.kind).get("cap", 0)) <= 0 or seen.size() >= 4:
			continue
		seen[b.kind] = true
		main.select_building(int(b.id))
		await qa.wait(0.5)
		await _hold("bldg_" + String(b.kind), main.hud_colony.panel, _run_sim, 40)
		main.deselect()
	s.colony.tech.unlock("farming")
	main.tech_screen.open(s)
	await qa.wait(0.4)
	await _hold("research", main.tech_screen, _run_sim, 40)
	await qa.shot("click_research")
	main.tech_screen.close()
	main.inventory.open(s)
	await qa.wait(0.4)
	await _hold("pack", main.inventory, _run_sim, 30)
	main.inventory.close()
	for w in [["gov", main.cit_ui.gov], ["people", main.cit_ui.people]]:
		if w[1] == null:
			continue
		w[1].open()
		await qa.wait(0.5)
		await _hold(w[0], w[1], _run_sim, 40)
		w[1].close()
	await qa.frames(4)

func _award() -> void:
	var es = main.econ_screen
	es.use_fake(Fake.make("boom"))
	es.open(s)
	es.show_page("contracts")
	await qa.wait(0.6)
	var got := []
	var rec := func(cmd: Dictionary): got.append(String(cmd.get("type", cmd.get("t", "?"))))
	es.command.connect(rec)
	for i in 12:
		var keys: Array = es.pages.contracts.award_btns.keys()
		if keys.is_empty():
			print("CLICKQA note: no Award button in the fake")
			break
		var b: Button = es.pages.contracts.award_btns[keys[i % keys.size()]]
		var p: Vector2 = qa.center_of(b)
		await qa.point(p)
		if root.gui_get_hovered_control() != b:
			continue
		var n := got.size()
		qa.button_event(MOUSE_BUTTON_LEFT, true, p)
		await qa.frames(2)
		if i % 3 > 0:
			_econ_new()
		await qa.wait(0.1 if i % 3 == 1 else 0.35)
		qa.button_event(MOUSE_BUTTON_LEFT, false, p)
		await qa.wait(0.3)
		_count("award", got.size() == n + 1, "try %d (%s): sent %d" % [i, ["no new data", "100 ms press", "350 ms press"][i % 3], got.size() - n])
	await qa.shot("click_award")
	es.command.disconnect(rec)
	es.close()
	es.source.fake = {}
