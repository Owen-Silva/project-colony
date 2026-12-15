extends SceneTree
## Lane v023-econphone: the economy window at any resolution in the running game (main.tscn), from a real chartered
## sandbox town (freight_shots.gd's start), then again on the "big" fake snapshot (every tab has content: Officials,
## Exchange). Clicks every shown tab with a real mouse click and shoots it; on a phone-sized window (393x852, 320x568)
## also the bottom of a page that scrolls, and checks:
##   - the panel sits inside the window; the page never scrolls sideways (its width fits the page scroll);
##   - every shown text and button sits inside the panel across, and inside the window when it is not in the page
##     scroll (in it: inside the scroll's box, or wholly below / above it: reachable by scrolling);
##   - every shown button is at least EconPhone.TAP_ART art px tall and wide; Close closes the window.
## Desktop (--compare): every tab's panel is pixel-for-pixel the "before" run's (the same tool run on the base commit's
## ui/econ with --tag=<res>before), so the phone work cannot move the desktop window.
##   godot --path . --resolution 393x852 --rendering-driver opengl3 -s tools/qa/econphone_qa.gd -- --out=shots --tag=393
## Output: ECONPHONESHOT <path>, ECONPHONE PASS|FAIL <what> | <got>, then
## "ECONPHONE SUMMARY pass=.. fail=.. shots=.. errors=.. res=..".

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const Commands = preload("res://sim/commands.gd")
const Sandbox = preload("res://sim/sandbox.gd")
const Fake = preload("res://tools/econ_ui_fake.gd")
const GameTheme = preload("res://ui/game_theme.gd")

class Errs extends Logger:
	var count := 0
	func _log_error(_f: String, file: String, line: int, code: String, why: String, _e: bool, kind: int,
			_bt: Array[ScriptBacktrace]) -> void:
		if kind == ERROR_TYPE_ERROR or kind == ERROR_TYPE_SCRIPT:
			count += 1
			print("ECONPHONE error %s:%d %s" % [file, line, why if why != "" else code])

var main
var s
var es
var out := "shots"
var tag := "x"
var compare := false
var errs := Errs.new()
var npass := 0
var nfail := 0
var nshot := 0
var rects := {}          # shot name -> panel rect (desktop before/after compare)
var masks := {}          # shot name -> [Rect2] skipped by the compare (Buy out buttons: their text changed on purpose)

func _initialize() -> void:
	OS.add_logger(errs)
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			out = a.substr(6)
		elif a.begins_with("--tag="):
			tag = a.substr(6)
		elif a == "--compare":
			compare = true
	DirAccess.make_dir_recursive_absolute(out)
	main = load("res://main.tscn").instantiate()
	root.add_child(main)
	_run.call_deferred()

func _frames(n: int) -> void:
	for i in n:
		await process_frame

func settle() -> void:
	await _frames(2)
	await create_timer(0.5).timeout
	await _frames(2)

func check(ok: bool, what: String, got: String) -> void:
	if ok:
		npass += 1
	else:
		nfail += 1
	print("ECONPHONE %s %s | %s" % ["PASS" if ok else "FAIL", what, got])

## Desktop compare only: stop every time-driven ticker tape (Exchange) at its start, so the before and after
## shots do not differ by how far the tape had scrolled. Returns how many were frozen.
func _freeze_tapes(n: Node) -> int:
	var k := 0
	if "strip" in n and "off" in n and "moves" in n:
		n.set_process(false)
		n.off = 0.0
		if n.strip != null:
			(n.strip as Control).position.x = 0
		k += 1
	for c in n.get_children():
		k += _freeze_tapes(c)
	return k

func shot(name: String) -> String:
	if not phone():
		_freeze_tapes(es.panel)
	await _frames(3)
	var img: Image = root.get_texture().get_image()
	nshot += 1
	var p := out.path_join("econphone-%s-%s.png" % [name, tag])
	img.save_png(p)
	rects[name] = es.panel.get_global_rect()
	# Job 2 (Buy out shows its price) changes those buttons' text on purpose: the compare skips their boxes.
	var skip: Array = []
	for b in es.panel.find_children("BuyOut_*", "Button", true, false):
		if (b as Control).is_visible_in_tree():
			skip.append(_rect(b))
	masks[name] = skip
	print("ECONPHONESHOT %s %s panel %s" % [p, img.get_size(), es.panel.get_global_rect()])
	return p

func _mouse_move(at: Vector2) -> void:
	main.mouse_override = at
	var mv := InputEventMouseMotion.new()
	mv.position = at
	mv.global_position = at
	root.push_input(mv, true)
	await process_frame

func _mouse_button(at: Vector2, down: bool) -> void:
	var e := InputEventMouseButton.new()
	e.button_index = MOUSE_BUTTON_LEFT
	e.pressed = down
	e.position = at
	e.global_position = at
	e.button_mask = MOUSE_BUTTON_MASK_LEFT if down else 0
	root.push_input(e, true)
	await process_frame

func click(cn: Control) -> void:
	var at: Vector2 = cn.get_global_transform_with_canvas() * (cn.size * 0.5)
	await _mouse_move(at)
	await _mouse_button(at, true)
	await _mouse_button(at, false)
	main.mouse_override = Vector2(4, 4)

func phone() -> bool:
	return "phone" in es and bool(es.phone)

func _rect(c: Control) -> Rect2:
	var xf: Transform2D = c.get_global_transform_with_canvas()
	return Rect2(xf.origin, c.size * xf.get_scale())

## A label whose text is wider than its box (clipped or trimmed to "...").
func _cut(l: Label) -> bool:
	if not l.clip_text and l.text_overrun_behavior == TextServer.OVERRUN_NO_TRIMMING:
		return false
	if l.autowrap_mode != TextServer.AUTOWRAP_OFF or l.text.contains("\n"):
		return false
	var f: Font = l.get_theme_font(&"font")
	var w: float = f.get_string_size(l.text, HORIZONTAL_ALIGNMENT_LEFT, -1, l.get_theme_font_size(&"font_size")).x
	return w > l.size.x + 1.0

## Diagnostics: the deepest shown nodes whose minimum width is over `lim` (what keeps a page too wide).
func _widest(c: Control, lim: float) -> String:
	var out: Array = []
	for n in c.find_children("*", "Control", true, false):
		var cc := n as Control
		if not cc.is_visible_in_tree() or cc.get_combined_minimum_size().x <= lim + 0.5:
			continue
		var deeper := false
		for ch in cc.get_children():
			if ch is Control and (ch as Control).visible and (ch as Control).get_combined_minimum_size().x > lim + 0.5:
				deeper = true
				break
		if not deeper:
			out.append("%s(%s) min %s custom %s" % [cc.name, cc.get_class(), cc.get_combined_minimum_size(), cc.custom_minimum_size])
	return "" if out.is_empty() else " | too wide: " + "; ".join(out.slice(0, 4))

## The phone checks for the tab on screen now.
func phone_checks(where: String) -> void:
	var vr: Rect2 = root.get_visible_rect().grow(1)
	var pr: Rect2 = es.panel.get_global_rect()
	check(vr.encloses(pr), where + " panel inside the window", "panel %s view %s" % [pr, root.get_visible_rect().size])
	var ps: ScrollContainer = es.page_scroll
	var hb := ps.get_h_scroll_bar()
	var pg: Control = es.pages.get(es.current)
	var pw: float = pg.get_combined_minimum_size().x if pg != null and pg.visible else 0.0
	check(not hb.visible and pw <= ps.size.x - ps.get_v_scroll_bar().size.x * float(ps.get_v_scroll_bar().visible) + 0.5,
		where + " no sideways scroll", "page needs %.0f, scroll %.0f, h bar %s%s" % [pw, ps.size.x, hb.visible,
		"" if pg == null else _widest(pg, ps.size.x - ps.get_v_scroll_bar().size.x * float(ps.get_v_scroll_bar().visible))])
	var cr: Rect2 = _rect(ps.get_child(0) as Control) if ps.get_child_count() > 0 else _rect(ps)
	for ch in ps.get_children():
		if ch is Control and not (ch is ScrollBar) and (ch as Control).visible:
			cr = _rect(ch)
			break
	var tap := float(GameTheme.px(es.EconPhone.TAP_ART)) - 0.5
	var off: Array = []
	var small: Array = []
	var cut: Array = []
	var n := 0
	for c in es.panel.find_children("*", "Control", true, false):
		if not ((c is Label) or (c is BaseButton)) or not c.is_visible_in_tree():
			continue
		if c is Label and String(c.text).strip_edges() == "":
			continue
		n += 1
		var r := _rect(c)
		# A clipped strip that moves its text by design (the exchange ticker): judge the strip, not each moving label.
		var k := c.get_parent() as Control
		while k != null and k != es.panel:
			if not (k is Container) and k.clip_contents:
				r = _rect(k)
				break
			k = k.get_parent() as Control
		var inside_scroll: bool = ps.is_ancestor_of(c)
		var ok_x: bool = r.position.x >= pr.position.x - 1.0 and r.end.x <= pr.end.x + 1.0
		# In the page scroll: reachable when it lies inside the scrolled content (scrolling brings it into view).
		var ok_y: bool = (not inside_scroll and vr.encloses(r)) or (inside_scroll
			and r.position.y >= cr.position.y - 1.0 and r.end.y <= cr.end.y + 1.0)
		if not (ok_x and ok_y):
			off.append("%s '%s' %s" % [c.name, String(c.get("text")).left(24), r])
		if c is BaseButton and (r.size.y < tap or r.size.x < tap):
			small.append("%s '%s' %s" % [c.name, String(c.get("text")).left(16), r.size])
		if c is Label and _cut(c):
			cut.append("%s '%s'" % [c.name, String(c.text).left(30)])
	check(off.is_empty(), where + " texts and buttons inside the panel / reachable", "%d shown, %d off: %s" % [n, off.size(),
		"; ".join(off.slice(0, 5))])
	check(small.is_empty(), where + " buttons at least the tap floor", "%d small: %s" % [small.size(), "; ".join(small.slice(0, 5))])
	# Cells trimmed to "..." (fixed-width table cells): reported, a check only on the phone where the reflow owns them.
	check(cut.is_empty(), where + " no text cut short", "%d cut: %s" % [cut.size(), "; ".join(cut.slice(0, 6))])

## Every shown tab: a real click, the checks, a shot (and on a phone the bottom of a page that scrolls).
func tabs_pass(suffix: String) -> void:
	var states: Array = []
	for p in es.PAGES:
		var pid: String = p[0]
		if not es.tab_shown(pid):
			states.append("%s=hidden" % pid)
			continue
		var tb: Button = es.tab_buttons[pid]
		await click(tb)
		await settle()
		check(es.current == pid, "%s%s: a click on the tab opens it" % [pid, suffix], "current %s" % es.current)
		var nm := pid + suffix
		await shot(nm)
		states.append("%s=shown" % pid)
		if phone():
			phone_checks(nm)
			var vb: ScrollBar = es.page_scroll.get_v_scroll_bar()
			if vb.max_value > vb.page + 1.0:
				es.page_scroll.scroll_vertical = int(vb.max_value)
				await settle()
				phone_checks(nm + " (bottom)")
				await shot(nm + "-end")
				es.page_scroll.scroll_vertical = 0
		else:
			var pr: Rect2 = es.panel.get_global_rect()
			check(root.get_visible_rect().grow(1).encloses(pr), nm + " panel inside the window", "panel %s" % pr)
	print("ECONPHONE TABS %s%s: %s" % [tag, suffix, "; ".join(states)])

## Desktop: each shot's panel region against the base commit's run (--tag=<tag>before), pixel for pixel.
func compare_desktop() -> void:
	var f := FileAccess.open(out.path_join("econphone_rects_%sbefore.json" % tag), FileAccess.READ)
	if f == null:
		check(false, "desktop compare: before run's rects", "missing " + out.path_join("econphone_rects_%sbefore.json" % tag))
		return
	var before: Dictionary = JSON.parse_string(f.get_as_text())
	for nm in rects:
		var a := Image.load_from_file(out.path_join("econphone-%s-%sbefore.png" % [nm, tag]))
		var b := Image.load_from_file(out.path_join("econphone-%s-%s.png" % [nm, tag]))
		if a == null or b == null or a.get_size() != b.get_size():
			check(false, "desktop %s identical to before" % nm, "image missing (before %s)" % (a != null))
			continue
		var r: Rect2 = rects[nm]
		var br = before.get(nm, [])
		var same_rect: bool = br is Array and br.size() == 4 and absf(br[0] - r.position.x) < 0.5 and absf(br[1] - r.position.y) < 0.5 \
			and absf(br[2] - r.size.x) < 0.5 and absf(br[3] - r.size.y) < 0.5
		var diff := 0
		var tot := 0
		# The panel's rounded corners show the live (animated) world through them: skip a corner square each.
		var cs := 3 * GameTheme.ui_scale
		for y in range(int(r.position.y), int(r.end.y)):
			var ey := y < int(r.position.y) + cs or y >= int(r.end.y) - cs
			for x in range(int(r.position.x), int(r.end.x)):
				if ey and (x < int(r.position.x) + cs or x >= int(r.end.x) - cs):
					continue
				var masked := false
				for m: Rect2 in masks.get(nm, []):
					if m.has_point(Vector2(x + 0.5, y + 0.5)):
						masked = true
						break
				if masked:
					continue
				tot += 1
				var ca := a.get_pixel(x, y)
				var cb := b.get_pixel(x, y)
				if absf(ca.r - cb.r) > 0.03 or absf(ca.g - cb.g) > 0.03 or absf(ca.b - cb.b) > 0.03:
					diff += 1
		check(same_rect and diff == 0, "desktop %s identical to before (panel %s)" % [nm, r],
			"panel before %s, %d of %d px differ (corner squares %d px, %d Buy out buttons skipped)" % [br, diff, tot, cs,
			(masks.get(nm, []) as Array).size()])

func _run() -> void:
	await _frames(20)
	s = Sim.new()
	s.new_game(7)
	s.enqueue(Commands.set_difficulty(0, Defs.Difficulty.CHILL))
	Sandbox.setup_new(s, "town", true)
	var e = s.colony.econ
	if e == null or not e.chartered():
		check(false, "chartered town", "no charter")
		_finish()
		return
	for d in 3:
		for i in Defs.DAY_TICKS:
			s.step()
	main._attach(s)
	if main.title != null and main.title.visible:
		main.title.visible = false
	if main.landing_laws != null and main.landing_laws.is_open():
		main.landing_laws.close()
	main.mouse_override = Vector2(4, 4)
	s.paused = true
	await settle()
	main.open_econ()
	await settle()
	es = main.econ_screen
	var vs: Vector2 = root.get_visible_rect().size
	print("ECONPHONE view %s ui_scale %d phone %s" % [vs, GameTheme.ui_scale, phone()])
	var want_phone: bool = vs.x < 640.0 * float(GameTheme.ui_scale) and vs.x >= 320.0
	check(not ("phone" in es) or phone() == want_phone, "layout for %s" % vs, "phone %s (want %s)" % [phone(), want_phone])
	if phone():
		check(es.close_btn.is_visible_in_tree(), "Close button shown", "visible %s" % es.close_btn.is_visible_in_tree())
		await click(es.close_btn)
		await settle()
		check(not es.is_open(), "a tap on Close closes the window", "open %s" % es.is_open())
		main.open_econ()
		await settle()
	await tabs_pass("")
	if not phone():
		await click(es.tab_buttons["overview"])
		await settle()
		await shot("desktop")
	# The "big" fake: every tab with content (Officials, Exchange, a full Businesses list).
	es.use_fake(Fake.make("big"))
	es.show_page("overview")
	await settle()
	await tabs_pass("-big")
	if tag.ends_with("before"):
		var d := {}
		for nm in rects:
			var r: Rect2 = rects[nm]
			d[nm] = [r.position.x, r.position.y, r.size.x, r.size.y]
		var f := FileAccess.open(out.path_join("econphone_rects_%s.json" % tag), FileAccess.WRITE)
		f.store_string(JSON.stringify(d))
		f.close()
	elif compare:
		compare_desktop()
	_finish()

func _finish() -> void:
	if errs.count > 0:
		check(false, "script errors", "%d logged" % errs.count)
	print("ECONPHONE SUMMARY pass=%d fail=%d shots=%d errors=%d res=%s" % [npass, nfail, nshot, errs.count, tag])
	quit(0 if nfail == 0 and errs.count == 0 else 1)
