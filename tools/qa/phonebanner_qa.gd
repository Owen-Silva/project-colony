extends SceneTree
## Lane v023-phonebanner: the STORAGE FULL banner (ui/survival_hud.gd _place_banner) and the Build dock's header
## (game/build_mode.gd _layout) at phone sizes, in a running colony (citizens + wage jobs on), game paused, storage
## filled. Sizes 1280x720, 393x852, 320x568, 1920x1080; the phone sizes are reached by a same-scale resize from
## 1024x600 (ui scale 1), the real bug path (tools/qa/topbar_fit_qa.gd). At each size:
##   - the banner shows, lies inside the window, and its text shows whole (no word wider than the label, no line
##     wider than the label when unwrapped, the label inside the banner);
##   - the banner stays clear of the minimap, the resource bar (top_rect), the clock card and the Speed/Zoom badge;
##   - "Place storage" lies inside the banner and the window, and a REAL click on it puts storage in hand;
##   - phone sizes: with Build mode on, the dock is clear of the resource bar and of the banner (1280 / 1920: the
##     dock's RECT only, for the before/after compare).
## Prints "PHONEBANNER RECT" lines (banner, label, button, text) for the before/after desktop compare, PASS / FAIL
## lines, "PHONEBANNER summary: N pass, M fail" and "PHONEBANNER GATE OK" (0 fails).
## Shots: phonebanner-<w>.png, phonebanner-dock-<w>.png.
##   xvfb-run ... godot --path . --rendering-driver opengl3 --resolution 1280x720 -s tools/qa/phonebanner_qa.gd --no-title -- --out=shots

const QA = preload("res://tools/qa/qa_lib.gd")
const Sim = preload("res://sim/sim.gd")
const UiApi = preload("res://sim/citizens/ui_api.gd")
const HostColony = preload("res://sim/citizens/host_colony.gd")
const GameTheme = preload("res://ui/game_theme.gd")

var main
var qa
var out := "shots"
var fails := 0
var passes := 0

func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			out = a.substr(6)
	DirAccess.make_dir_recursive_absolute(out)
	Sim.citizens_new_worlds = true
	HostColony.jobs_new_worlds = true
	main = load("res://main.tscn").instantiate()
	root.add_child(main)
	qa = QA.new(self, out)
	qa.main = main
	_run.call_deferred()

func check(what: String, ok: bool, detail: String = "") -> bool:
	if ok:
		passes += 1
	else:
		fails += 1
	print("PHONEBANNER %s %s %s" % ["PASS" if ok else "FAIL", what, detail])
	return ok

## "" when the label shows its whole text inside `box`, else why not.
func _text_cut(l: Label, box: Rect2) -> String:
	var r := l.get_global_rect()
	var f: Font = l.get_theme_font("font")
	var fs := l.get_theme_font_size("font_size")
	var wrapped := l.autowrap_mode != TextServer.AUTOWRAP_OFF
	for line in l.text.split("\n"):
		if wrapped:
			for w in line.split(" ", false):
				var ww := f.get_string_size(w, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
				if ww > r.size.x + 1.0:
					return "word '%s' needs %.0f px, has %.0f" % [w, ww, r.size.x]
		else:
			var lw := f.get_string_size(line, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
			if lw > r.size.x + 1.0:
				return "'%s' needs %.0f px, has %.0f" % [line, lw, r.size.x]
	if l.get_line_count() > l.get_visible_line_count() and l.max_lines_visible >= 0:
		return "%d lines, %d visible" % [l.get_line_count(), l.get_visible_line_count()]
	if not box.grow(0.5).encloses(r):
		return "label %s leaves the banner %s" % [r, box]
	return ""

func _rects() -> Dictionary:
	var hs = main.hud_survival
	return {
		"bar": main.hud_colony.top_rect(),
		"mm": main.minimap.get_global_rect() if main.minimap is Control and main.minimap.is_visible_in_tree() else Rect2(),
		"card": hs.card_rect(),
		"banner": hs.banner_rect(),
		"badge": main.hud_colony.badge_rect(),
		"badge_label": _badge_label(),
	}

## The Speed/Zoom badge's real label on screen (empty while hidden or blank).
func _badge_label() -> Rect2:
	var sl: Label = main.hud.status_label
	return sl.get_global_rect() if sl != null and sl.is_visible_in_tree() and sl.text != "" else Rect2()

func _at(sz: Vector2i) -> void:
	await qa.set_window(sz)
	await qa.frames(20)
	await qa.wait(1.2)
	await qa.frames(10)
	var hs = main.hud_survival
	var t := "%dx%d" % [sz.x, sz.y]
	var view := Rect2(Vector2.ZERO, root.get_visible_rect().size)
	var R := _rects()
	var br: Rect2 = R.banner
	var bl: Label = hs.banner_label
	var bb: Button = hs.banner_button
	var bbr := bb.get_global_rect() if bb.is_visible_in_tree() else Rect2()
	print("PHONEBANNER RECT %s banner %s label %s button %s text '%s' ui_scale %d | bar %s minimap %s card %s" % [t, br,
		bl.get_global_rect(), bbr, bl.text.replace("\n", " / "), GameTheme.ui_scale, R.bar, R.mm, R.card])
	check(t + ": banner shows", br.has_area(), str(br))
	check(t + ": banner inside the window", view.grow(0.5).encloses(br), "banner %s view %s" % [br, view.size])
	var why := _text_cut(bl, br)
	check(t + ": banner text shows whole", why == "", why)
	check(t + ": banner clear of the minimap", not br.intersects(R.mm), "banner %s minimap %s" % [br, R.mm])
	check(t + ": banner clear of the resource bar", not br.intersects(R.bar), "banner %s bar %s" % [br, R.bar])
	check(t + ": banner clear of the clock card", not br.intersects(R.card), "banner %s card %s" % [br, R.card])
	check(t + ": banner clear of the Speed/Zoom badge", not br.intersects(R.badge) and not br.intersects(R.badge_label),
		"banner %s badge %s label %s" % [br, R.badge, R.badge_label])
	check(t + ": Place storage inside the banner and the window", bbr.has_area() and br.grow(0.5).encloses(bbr)
		and view.grow(0.5).encloses(bbr), "button %s banner %s" % [bbr, br])
	await qa.shot("phonebanner-%d" % sz.x)
	# The REAL button: a click at its centre puts storage in hand.
	main.set_hand("")
	await qa.frames(3)
	await qa.click(bb)
	await qa.frames(4)
	check(t + ": clicking Place storage puts storage in hand", main.build_kind == "storage", "hand '%s'" % main.build_kind)
	main.set_hand("")
	if main.build_mode != null and main.build_mode.active:
		main.build_mode.leave(true)
	await qa.frames(6)

## Phone sizes: Build mode on, the dock's header against the bar (and the banner).
func _dock_at(sz: Vector2i) -> void:
	var phone := sz.x < 480
	if phone:
		await qa.set_window(Vector2i(1024, 600))
		await qa.wait(0.5)
	await qa.set_window(sz)
	await qa.frames(10)
	main.build_mode.enter()
	await qa.frames(20)
	await qa.wait(0.6)
	var t := "%dx%d dock" % [sz.x, sz.y]
	var view := Rect2(Vector2.ZERO, root.get_visible_rect().size)
	var R := _rects()
	var dk: Control = main.build_mode.dock
	var dr := dk.get_global_rect() if dk != null and dk.is_visible_in_tree() else Rect2()
	print("PHONEBANNER RECT %s dock %s bar %s banner %s card %s" % [t, dr, R.bar, R.banner, R.card])
	check(t + ": dock shows", dr.has_area(), str(dr))
	if not phone:                        # desktop: RECT only (the before/after compare), placement unchanged by this lane
		await qa.shot("phonebanner-dock-%d" % sz.x)
		main.build_mode.leave(true)
		await qa.frames(6)
		return
	check(t + ": dock clear of the resource bar", not dr.intersects(R.bar), "dock %s bar %s" % [dr, R.bar])
	check(t + ": dock clear of the clock card", not dr.intersects(R.card), "dock %s card %s" % [dr, R.card])
	check(t + ": banner clear of the dock", not R.banner.intersects(dr), "banner %s dock %s" % [R.banner, dr])
	check(t + ": banner clear of the Speed/Zoom badge", not R.banner.intersects(R.badge) and not R.banner.intersects(R.badge_label),
		"banner %s badge %s label %s" % [R.banner, R.badge, R.badge_label])
	check(t + ": banner clear of the minimap", not R.banner.intersects(R.mm), "banner %s minimap %s" % [R.banner, R.mm])
	check(t + ": banner inside the window", view.grow(0.5).encloses(R.banner), "banner %s view %s" % [R.banner, view.size])
	await qa.shot("phonebanner-dock-%d" % sz.x)
	main.build_mode.leave(true)
	await qa.frames(6)

func _run() -> void:
	await qa.frames(10)
	var ok: bool = await qa.until(func(): return main.sim != null and main.hud_colony != null and main.hud_survival != null, 30.0)
	check("game running", ok)
	if not ok:
		_end()
		return
	await qa.wait(3.0)
	var s = main.sim
	for i in 6:                          # ~4 game minutes: families form, people take jobs
		for j in 1200:
			s.step()
		await qa.frames(1)
	s.paused = true
	var c = s.colony
	var st0: Array = c.stock.duplicate()
	var free: int = c.storage_free()
	if free > 0:
		c.stock[0] += free
	main.hud_colony.poll_now()
	await qa.frames(10)
	var hs = main.hud_survival
	check("storage full", hs.goods_room(c) <= 0, "free %d" % int(c.storage_free()))
	var was: Vector2i = root.size
	for sz in [Vector2i(1280, 720), Vector2i(393, 852), Vector2i(320, 568), Vector2i(1920, 1080)]:
		if sz.x == 393:
			await qa.set_window(Vector2i(1024, 600))
			await qa.wait(0.5)
		await _at(sz)
	for sz in [Vector2i(1280, 720), Vector2i(1920, 1080), Vector2i(393, 852), Vector2i(320, 568)]:
		await _dock_at(sz)
	for r in st0.size():
		c.stock[r] = st0[r]
	await qa.set_window(was)
	_end()

func _end() -> void:
	print("PHONEBANNER summary: %d pass, %d fail" % [passes, fails])
	print("PHONEBANNER GATE OK" if fails == 0 else "PHONEBANNER GATE BAD")
	quit(0 if fails == 0 else 1)
