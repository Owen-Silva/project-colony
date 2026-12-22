extends SceneTree
## Goal cards screenshots (lane goal-cards-shots), citizens ON, at 1280x720 and 2560x1440 ("goal_<name>_<height>.png"):
##   strip        the strip of 3 cards on a fresh colony
##   check        a picked goal ("Full bellies"): step 0 met ([x], dimmed), step 1 the next (highlighted)
##   busy_strip   the strip with the starter Controls card, STORAGE FULL and a "Saved" toast
##   busy_check   the checklist under the starter Controls card, with STORAGE FULL and a "Saved" toast
##                (busy_strip: the strip is taller than the room left, so it waits hidden while the card is up)
##   reopen       the dismissed state (the small "Goals" button)
##   wait_pressed the strip after pressing the held-back strip's "Goals" wait button (Controls card up, no banner)
##   wait_banner_pressed  the same press with STORAGE FULL up too: the full strip still has no room, so the compact
##                strip (descriptions folded) shows (lane goal-cards-4)
##   wait_panel   the same press with the compact strip turned off (shots only): the centred "Choose a goal" panel
## Build mode (lane army-ui-pvp), at 1280x720, 1366x768, 1920x1080 and 2560x1440, with the Build picker docked on the
## left (its citizens key "Family: families build these for themselves" under the title):
##   build_reopen the small "Goals" button   build_check the checklist   build_strip the strip of 3 cards
## Each shot also saves a nearest-neighbour crop of the left column ("goal_<name>_<height>_crop.png", 2x at 720).
## Goal state is set directly on sim.players[me].goals (a shot-only edit) and the UI is refreshed by hand.
## Every shot logs "GOAL SHOT <name> <w>x<h>" (8 a size = 16, plus 3 Build shots a size at 4 sizes = 12: 28) plus
## "GOAL RECT" / "GOAL OVERLAP" / "GOAL CLEAR" lines: the column's rect against the Controls card, the banner, the toast,
## the res bar, the bottom cluster, the menu bar and every open side panel (Build mode's picker "buildpanel", the
## colony HUD's right-docked "side<i>": the building panel, the minimap).
## Usage: <godot> --path . --resolution 1280x720 -s tools/qa/goal_shots.gd -- --no-title --out=DIR
## Cloud: tools/qa/cloud_goal_shots.sh

const SIZES := [Vector2i(1280, 720), Vector2i(2560, 1440)]
const BUILD_SIZES := [Vector2i(1280, 720), Vector2i(1366, 768), Vector2i(1920, 1080), Vector2i(2560, 1440)]

var main
var out := "shots"
var _q: Array = []                  # [wait seconds, Callable] run in order
var _t := 0.0
var _stock: Array = []
var _shots := 0

func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			out = a.substr(6)
	DirAccess.make_dir_recursive_absolute(out)
	load("res://sim/sim.gd").citizens_new_worlds = true   # citizens ON (the static is read by new_game in main._ready)
	main = load("res://main.tscn").instantiate()
	root.add_child(main)
	_q.append([3.0, func(): _boot()])
	for i in SIZES.size():
		var sz: Vector2i = SIZES[i]
		var tag := str(sz.y)
		_q.append([0.2, func(): root.get_window().size = sz; Input.warp_mouse(Vector2(sz) - Vector2(4, 4))])
		_q.append([1.0, func(): print("GOAL window %s (asked %s) ui_scale %s" % [root.get_window().size, sz, load("res://ui/game_theme.gd").ui_scale])])
		_steps(tag)
	for i in BUILD_SIZES.size():
		var sz: Vector2i = BUILD_SIZES[i]
		var tag := str(sz.y)
		_q.append([0.2, func(): root.get_window().size = sz; Input.warp_mouse(Vector2(sz) - Vector2(4, 4))])
		_q.append([1.0, func(): print("GOAL window %s (asked %s) ui_scale %s" % [root.get_window().size, sz, load("res://ui/game_theme.gd").ui_scale])])
		_build_steps(tag)
	_q.append([0.3, func(): print("GOAL SHOTS total %d" % _shots); print("GOAL DONE")])

func _process(d: float) -> bool:
	_t += d
	if _q.is_empty():
		return true
	if _t >= float(_q[0][0]):
		var step: Callable = _q.pop_front()[1]
		_t = 0.0
		step.call()
	return _q.is_empty()

func _boot() -> void:
	var s = main.sim
	print("GOAL boot window %s citizens %s" % [root.get_window().size, "on" if s.colony.cit != null else "off"])
	if main.landing_laws != null and main.landing_laws.is_open():
		main.landing_laws.close()
		print("GOAL closed the landing laws card")
	if main.helper != null and main.helper.is_open():
		print("GOAL helper is open (modal)")
	_sh().close_help()
	var a = main.get_node_or_null("Alerts")
	if a != null and a.goal_ui == null:
		a.poll()
	print("GOAL ui %s modal %s" % [_ui(), main._modal()])

func _ui():
	var a = main.get_node_or_null("Alerts")
	return a.goal_ui if a != null else null

func _sh():
	return main.get("hud_survival")

func _goals():
	return main.sim.players[int(main.me)].goals

## Shot-only goal state: mode "strip", "check" (Full bellies, step 0 met) or "reopen".
func _goal_state(mode: String) -> void:
	var g = _goals()
	g.active = ""
	g.steps = 0
	g.dismissed = false
	match mode:
		"check":
			g.active = "food"
			g.steps = 1
		"reopen":
			g.dismissed = true
	var u = _ui()
	if u == null:
		print("GOAL SKIP no goal_ui")
		return
	u._hold = 0.0
	u.form = ""                       # a fresh choice: drawn full until a press asks for more
	u.refresh()
	print("GOAL STATE %s shown=%s offered=%s col_min=%s view=%s placed=%s help=%s" % [mode, u.shown, u.offered, u.col.get_combined_minimum_size(), u.root.size, u.placed, _sh().help_rect()])

func _steps(tag: String) -> void:
	_q.append([0.1, func(): _sh().close_help(); _fill(false); _goal_state("strip")])
	_q.append([0.6, func(): _goal_state("strip"); _shot("strip_%s" % tag)])
	_q.append([0.1, func(): _goal_state("check")])
	_q.append([0.6, func(): _goal_state("check"); _shot("check_%s" % tag)])
	_q.append([0.1, func(): _sh().show_help(); _sh().set_help_full(false); _fill(true); main.hud.toast("Saved"); _goal_state("strip")])
	_q.append([0.5, func(): _fill(true); _goal_state("strip"); _shot("busy_strip_%s" % tag)])
	_q.append([0.1, func(): _press_wait(tag, "banner")])
	_q.append([0.4, func(): _press_after(tag, "banner"); _shot("wait_banner_pressed_%s" % tag)])
	_q.append([0.1, func(): _ui().compact_ok = false; _sh().show_help(); _sh().set_help_full(false); _fill(true); _goal_state("strip")])
	_q.append([0.5, func(): _fill(true); _goal_state("strip"); _press_wait(tag, "panel")])
	_q.append([0.4, func(): _press_after(tag, "panel"); _shot("wait_panel_%s" % tag); _panel_esc()])
	_q.append([0.3, func(): _panel_closed(tag, "esc"); _press_wait(tag, "panel")])
	_q.append([0.2, func(): _panel_click(); _panel_closed(tag, "click"); _ui().compact_ok = true])
	_q.append([0.1, func(): _sh().show_help(); _sh().set_help_full(false); _fill(false); _goal_state("strip")])
	_q.append([0.5, func(): _goal_state("strip"); _press_wait(tag, "controls")])
	_q.append([0.5, func(): _shot("wait_pressed_%s" % tag)])
	_q.append([0.1, func(): _sh().show_help(); _sh().set_help_full(false); _fill(true); main.hud.toast("Saved"); _goal_state("check")])
	_q.append([0.5, func(): _fill(true); _goal_state("check"); _shot("busy_check_%s" % tag)])
	_q.append([0.1, func(): _sh().close_help(); _fill(false); _goal_state("reopen")])
	_q.append([0.6, func(): _goal_state("reopen"); _shot("reopen_%s" % tag)])

## Build mode on (key 1: the picker docked on the left), then the "Goals" button, the checklist and the strip over it.
func _build_steps(tag: String) -> void:
	_q.append([0.1, func(): _sh().close_help(); _fill(false); _build_on(true); _goal_state("reopen")])
	_q.append([0.8, func(): _goal_state("reopen"); _shot("build_reopen_%s" % tag)])
	_q.append([0.1, func(): _goal_state("check")])
	_q.append([0.6, func(): _goal_state("check"); _shot("build_check_%s" % tag)])
	_q.append([0.1, func(): _goal_state("strip")])
	_q.append([0.6, func(): _goal_state("strip"); _shot("build_strip_%s" % tag)])
	_q.append([0.1, func(): _build_on(false)])

func _build_on(on: bool) -> void:
	var bm = main.build_mode
	if on and not bm.active:
		bm.enter()
	elif not on and bm.active:
		bm.leave(true)
	print("GOAL BUILD %s active=%s dock=%s" % ["on" if on else "off", bm.active,
		bm.dock.get_global_rect() if bm.dock != null and bm.dock.is_visible_in_tree() else Rect2()])

## The held-back strip's "Goals" wait button, pressed (lane goal-cards-3): the Controls card goes away and the strip
## shows. Logs "GOAL WAIT PRESS <tag> <case> ok|FAIL|INFO before=<shown> after=<shown> help=<rect>".
## case "controls": only the Controls card holds the strip back -> the press must show the strip (ok/FAIL).
## case "banner": STORAGE FULL is up too; the banner moves under the clock once the card is gone, so the full strip
## still has no room at 720 -> the press must still show the choice in that refresh (the compact strip; lane
## goal-cards-4: a hard check now, was INFO).
## case "panel": as "banner" with the compact strip off (shots only) -> the press must open the centred panel.
func _press_wait(tag: String, kase: String) -> void:
	var u = _ui()
	if u == null:
		return
	var before: String = u.shown
	if before != "wait":
		print("GOAL WAIT PRESS %s %s FAIL before=%s (no wait button to press)" % [tag, kase, before])
		return
	u.wait_btn.pressed.emit()
	var want := "panel" if kase == "panel" else "strip"
	var ok: bool = _choice_up(u, want)
	print("GOAL WAIT PRESS %s %s %s before=%s after=%s form=%s help=%s placed=%s banner=%s" % [tag, kase,
		"ok" if ok else "FAIL", before, u.shown, u.form, _sh().help_rect(), u.placed, _sh().banner_rect()])

## The choice is on screen: the Controls card closed, the column (strip or panel) shown and placed, no wait button.
func _choice_up(u, want: String) -> bool:
	return not _sh().help_rect().has_area() and u.shown == want and u.col.visible and not u.wait_btn.visible \
		and u.placed.has_area()

## A few auto-refreshes after the press the choice is still up (nothing flips it back to the wait button).
func _press_after(tag: String, kase: String) -> void:
	var u = _ui()
	if u == null:
		return
	var ok: bool = _choice_up(u, "panel" if kase == "panel" else "strip")
	print("GOAL WAIT HOLD %s %s %s shown=%s form=%s layer=%d" % [tag, kase, "ok" if ok else "FAIL", u.shown, u.form, u.layer])

## Esc through the real input path (the panel's _input takes it before main's Esc chain).
func _panel_esc() -> void:
	for down: bool in [true, false]:
		var ev := InputEventKey.new()
		ev.physical_keycode = KEY_ESCAPE
		ev.keycode = KEY_ESCAPE
		ev.pressed = down
		Input.parse_input_event(ev)

## A click outside the panel (on its backdrop).
func _panel_click() -> void:
	var u = _ui()
	if u == null or u.shown != "panel":
		return
	var ev := InputEventMouseButton.new()
	ev.button_index = MOUSE_BUTTON_LEFT
	ev.pressed = true
	ev.position = Vector2(4, 4)
	u.backdrop.gui_input.emit(ev)

## The panel closed without hiding goals: back to the wait button (or the strip), layer 7, no menu opened by the Esc.
func _panel_closed(tag: String, how: String) -> void:
	var u = _ui()
	if u == null:
		return
	var ok: bool = u.shown in ["wait", "strip"] and not u.backdrop.visible and u.layer == 7 and not main._modal() \
		and not u.is_processing_input()
	print("GOAL PANEL CLOSE %s %s %s shown=%s layer=%d modal=%s" % [tag, how, "ok" if ok else "FAIL", u.shown, u.layer, main._modal()])

func _shot(name: String) -> void:
	var img: Image = root.get_texture().get_image()
	img.save_png("%s/goal_%s.png" % [out, name])
	_shots += 1
	print("GOAL SHOT %s %dx%d" % [name, img.get_width(), img.get_height()])
	_check(name)
	var u = _ui()
	if u != null and u.placed.has_area():
		var zoom := 2 if img.get_height() <= 800 else 1
		var ri := Rect2i(u.placed.grow(8)).intersection(Rect2i(Vector2i.ZERO, img.get_size()))
		var sub := img.get_region(ri)
		sub.resize(ri.size.x * zoom, ri.size.y * zoom, Image.INTERPOLATE_NEAREST)
		sub.save_png("%s/goal_%s_crop.png" % [out, name])
		print("GOAL CROP %s %s" % [name, sub.get_size()])

## The column's rect against every neighbour it must never cover.
func _check(name: String) -> void:
	var u = _ui()
	if u == null:
		print("GOAL OVERLAP %s no goal_ui" % name)
		return
	print("GOAL RECT %s shown=%s placed=%s modal=%s" % [name, u.shown, u.placed, main._modal()])
	if not u.placed.has_area():
		print("GOAL CLEAR %s (column hidden)" % name)
		return
	var hs = _sh()
	var hc = main.hud_colony
	var others := {
		"clock": hs.card_rect(), "controls": hs.help_rect(), "banner": hs.banner_rect(),
		"resbar": hc.top_rect(), "menubar": hc.menu_bar_rect(),
	}
	var br: Array = hc.bottom_rects()
	for i in br.size():
		others["bottom%d" % i] = br[i]
	var bm = main.build_mode
	if bm != null and bm.active and bm.dock != null and bm.dock.is_visible_in_tree():
		others["buildpanel"] = bm.dock.get_global_rect()
	var sr: Array = hc.side_rects()
	for i in sr.size():
		others["side%d" % i] = sr[i]
	var tb = main.hud.toast_box
	others["toast"] = tb.get_global_rect() if tb != null and tb.is_visible_in_tree() else Rect2()
	var bad := PackedStringArray()
	for k in others:
		var r: Rect2 = others[k]
		if r.has_area():
			print("GOAL RECT %s %s=%s" % [name, k, r])
			if r.intersects(u.placed):
				bad.append(k)
	if bad.is_empty():
		print("GOAL CLEAR %s" % name)
	else:
		print("GOAL OVERLAP %s %s" % [name, ",".join(bad)])

## Storage at capacity (a shot-only stock edit, restored after).
func _fill(on: bool) -> void:
	var c = main.sim.colony
	if on:
		if _stock.is_empty():
			_stock = c.stock.duplicate()
		var free: int = c.storage_free()
		if free > 0:
			c.stock[0] += free
	elif not _stock.is_empty():
		for r in _stock.size():
			c.stock[r] = _stock[r]
		_stock = []
