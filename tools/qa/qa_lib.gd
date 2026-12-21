extends RefCounted
## Shared QA input + screenshot helpers for tools/qa (play_driver.gd, checklist.gd). Real input only:
## every key, click, drag and wheel goes through Input.parse_input_event at the real screen point of a real UI node
## (found by node name or button text, never by hard-coded pixels).
##
## The cursor: the game reads the OS cursor (Viewport.get_mouse_position) for the ghost, gathering and hover, and a
## synthetic event does not move it. So `point()` warps the real cursor (Input.warp_mouse, works under xvfb) and sends
## a matching InputEventMouseMotion. If the warp does not take (no display server cursor, e.g. --headless), it falls
## back to main.mouse_override (the game's own test stand-in) and counts it in `cursor_fallbacks`.
##
## Usage: var qa = preload("res://tools/qa/qa_lib.gd").new(tree, out_dir); qa.main = <main node>; await qa.tap(KEY_E)

var tree: SceneTree
var main                    # game/main.gd node (set by the caller)
var out := "user://qa"      # screenshot / JSON folder (absolute path or user://)
var t0_ms := 0
var cursor_fallbacks := 0
var last_pos := Vector2.ZERO
var shots: Array = []       # file names written
var log_lines: Array = []   # every line printed through say()

func _init(p_tree: SceneTree, p_out: String) -> void:
	tree = p_tree
	out = p_out
	t0_ms = Time.get_ticks_msec()
	DirAccess.make_dir_recursive_absolute(out)

# --- Logging ---------------------------------------------------------------------------------

## Real seconds since start.
func real_s() -> float:
	return (Time.get_ticks_msec() - t0_ms) / 1000.0

## Game minutes (sim ticks / 1800), or -1 before a game exists.
func game_min() -> float:
	if main == null or main.get("sim") == null:
		return -1.0
	return main.sim.tick / 1800.0

## One log line: "<tag> g=<game min> r=<real s> <msg>". Everything the tools print goes through here.
func say(tag: String, msg: String) -> void:
	var line := "%s g=%.2f r=%.1f %s" % [tag, game_min(), real_s(), msg]
	log_lines.append(line)
	print(line)

func save_json(name: String, data) -> void:
	var f := FileAccess.open(out.path_join(name), FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify(data, "  "))
		f.close()

func save_text(name: String, text: String) -> void:
	var f := FileAccess.open(out.path_join(name), FileAccess.WRITE)
	if f != null:
		f.store_string(text)
		f.close()

# --- Waiting ---------------------------------------------------------------------------------

func frames(n: int = 1) -> void:
	for i in n:
		await tree.process_frame

func wait(sec: float) -> void:
	await tree.create_timer(sec, true, false, true).timeout

## Waits (frames) until cond.call() is true or `sec` real seconds pass. Returns the final cond value.
func until(cond: Callable, sec: float) -> bool:
	var end := Time.get_ticks_msec() + int(sec * 1000)
	while Time.get_ticks_msec() < end:
		if cond.call():
			return true
		await tree.process_frame
	return bool(cond.call())

# --- Screenshots -------------------------------------------------------------------------------

## lane play-1221: with clip_scan on, every shot also logs each visible Label / Button whose text does not fit its box
## (one "CLIP" line per new text), so a cut line is found on every screen a run visits, not only the ones looked at.
var clip_scan := false
var _clip_seen := {}

func _clip_scan(fname: String) -> void:
	var todo: Array = [tree.root]
	while not todo.is_empty():
		var n: Node = todo.pop_back()
		if n is CanvasLayer and not (n as CanvasLayer).visible:
			continue
		if n is Control and not (n as Control).visible:
			continue
		todo.append_array(n.get_children())
		var why := ""
		var t := ""
		if n is Label and n.is_visible_in_tree():
			var l := n as Label
			t = l.text
			if l.get_visible_line_count() < l.get_line_count() and l.max_lines_visible < 0:
				why = "%d of %d lines" % [l.get_visible_line_count(), l.get_line_count()]
			elif l.autowrap_mode == TextServer.AUTOWRAP_OFF and (l.clip_text or l.text_overrun_behavior != TextServer.OVERRUN_NO_TRIMMING):
				why = _too_wide(l, t, l.size.x)
		elif n is Button and n.is_visible_in_tree():
			var b := n as Button
			t = b.text
			if b.clip_text or b.text_overrun_behavior != TextServer.OVERRUN_NO_TRIMMING:
				why = _too_wide(b, t, b.size.x)
		if why == "" or t.strip_edges() == "" or _clip_seen.has(t):
			continue
		_clip_seen[t] = true
		say("CLIP", "%s | %s | %s | tooltip %s | %s" % [fname, why, t.replace("\n", " / ").left(160),
			"yes" if (n as Control).tooltip_text != "" else "no", str(n.get_path()).right(90)])

func _too_wide(c: Control, t: String, w: float) -> String:
	var f := c.get_theme_font("font")
	var need := 0.0
	for line in t.split("\n"):
		need = maxf(need, f.get_string_size(line, HORIZONTAL_ALIGNMENT_LEFT, -1, c.get_theme_font_size("font_size")).x)
	return "needs %d px, has %d" % [int(need), int(w)] if need > w + 1.0 else ""

func shot(name: String) -> String:
	await RenderingServer.frame_post_draw
	var img: Image = tree.root.get_texture().get_image()
	var fname := name.validate_filename() + ".png"
	if img != null and not img.is_empty():
		img.save_png(out.path_join(fname))
		shots.append(fname)
		say("SHOT", "%s %dx%d" % [fname, img.get_width(), img.get_height()])
		if clip_scan:
			_clip_scan(fname)
	else:
		say("SHOT", "%s FAILED (no image: headless?)" % fname)
	return fname

## Window size: DisplayServer + root content size (the game has no stretch mode, so viewport px = window px).
## lane ui-follow: also pin the window at the screen's top-left. Left where the 1280x720 start window sat (top ~440
## on the 2560x1600 xvfb screen), a 2560x1440 window hung ~280 px past the bottom; the X pointer is clamped to the screen, so a warp to a low button read back
## short (CURSOR ... using main.mouse_override), real motion events moved hover off the button between press and
## release, and the click was lost (the "UIX FAIL 2560x1440 title audit reach worlds" flake).
func set_window(sz: Vector2i) -> void:
	DisplayServer.window_set_size(sz)
	if DisplayServer.get_name() != "headless":
		DisplayServer.window_set_position(Vector2i.ZERO)
	tree.root.size = sz
	await frames(4)

# --- Finding UI nodes --------------------------------------------------------------------------

static func visible_in_tree(n: Node) -> bool:
	return n is CanvasItem and (n as CanvasItem).is_visible_in_tree()

## First node named `name` under `from` (or the whole tree), visible ones first.
func node(name: String, from: Node = null, need_visible := true) -> Node:
	var r: Node = from if from != null else tree.root
	var found: Array = r.find_children(name, "", true, false)
	for n in found:
		if not need_visible or visible_in_tree(n):
			return n
	return null

## First visible Button whose text (stripped) equals `text` (or contains it when partial).
func button(text: String, from: Node = null, partial := false) -> Button:
	var r: Node = from if from != null else tree.root
	for n in r.find_children("*", "Button", true, false):
		var b := n as Button
		if b == null or not b.is_visible_in_tree():
			continue
		var bt := b.text.strip_edges()
		if bt == text or (partial and bt.findn(text) >= 0):
			return b
	return null

## Screen (viewport) point of a Control's centre, through its canvas layer.
static func center_of(c: Control) -> Vector2:
	return c.get_global_transform_with_canvas() * (c.size * 0.5)

static func rect_of(c: Control) -> Rect2:
	var xf := c.get_global_transform_with_canvas()
	return Rect2(xf * Vector2.ZERO, c.size * xf.get_scale())

# --- Keys ------------------------------------------------------------------------------------

func key(k: Key, down: bool, shift := false, ctrl := false, unicode := 0) -> void:
	var e := InputEventKey.new()
	e.physical_keycode = k
	e.keycode = k
	e.pressed = down
	e.shift_pressed = shift
	e.ctrl_pressed = ctrl
	e.unicode = unicode if down else 0
	Input.parse_input_event(e)

func tap(k: Key, shift := false, ctrl := false, unicode := 0) -> void:
	key(k, true, shift, ctrl, unicode)
	await frames(2)
	key(k, false, shift, ctrl)
	await frames(2)

## Hold a key for `sec` real seconds.
func hold_key(k: Key, sec: float) -> void:
	key(k, true)
	await wait(sec)
	key(k, false)
	await frames(1)

## Types text into the focused control (LineEdit), one key event per character.
func type_text(text: String) -> void:
	for ch in text:
		var code := ch.unicode_at(0)
		var k: Key = KEY_SPACE if ch == " " else OS.find_keycode_from_string(ch.to_upper())
		if ch == "/":
			k = KEY_SLASH
		if k == KEY_NONE:
			k = KEY_UNKNOWN
		key(k, true, ch != ch.to_lower(), false, code)
		await frames(1)
		key(k, false)
		await frames(1)

## Click a LineEdit, select all, delete, type `text`.
func fill(edit: LineEdit, text: String) -> void:
	await click(edit)
	await tap(KEY_A, false, true)
	await tap(KEY_BACKSPACE)
	await type_text(text)

# --- Mouse -----------------------------------------------------------------------------------

## Moves the cursor to `pos` (viewport px): warp the real cursor + a motion event; falls back to mouse_override.
## Lane qanight-play: a window placed off every screen (the queue's --position 3200,0) can't get the real cursor; warping
## there only pins the user's own cursor to the screen edge. Then no warp: main.mouse_override stands in (counted in
## cursor_fallbacks); every event still goes through Input.parse_input_event at its position.
var _warp_ok := -1
func _can_warp() -> bool:
	if _warp_ok < 0:
		var wr := Rect2i(DisplayServer.window_get_position(), DisplayServer.window_get_size())
		_warp_ok = 0
		for i in DisplayServer.get_screen_count():
			if Rect2i(DisplayServer.screen_get_position(i), DisplayServer.screen_get_size(i)).intersects(wr):
				_warp_ok = 1
		say("CURSOR", "window %s on a screen: %s (off every screen: no cursor warp, main.mouse_override stands in)" % [wr, _warp_ok == 1])
	return _warp_ok == 1

func point(pos: Vector2) -> void:
	var e := InputEventMouseMotion.new()
	e.position = pos
	e.global_position = pos
	e.relative = pos - last_pos
	e.button_mask = _mask
	last_pos = pos
	if DisplayServer.get_name() != "headless" and _can_warp():
		Input.warp_mouse(pos)
	Input.parse_input_event(e)
	await frames(1)
	var got: Vector2 = tree.root.get_mouse_position()
	if main != null and tree.root.get_visible_rect().has_point(pos):   # off-window points can't be warped to
		if got.distance_to(pos) > 1.5:
			main.mouse_override = pos
			cursor_fallbacks += 1
			if cursor_fallbacks <= 3:
				say("CURSOR", "warp to %s read back %s: using main.mouse_override" % [pos, got])
		elif main.get("mouse_override") != null:
			main.mouse_override = null

var _mask := 0

func button_event(btn: MouseButton, down: bool, pos: Vector2, shift := false, ctrl := false) -> void:
	var e := InputEventMouseButton.new()
	e.button_index = btn
	e.pressed = down
	e.position = pos
	e.global_position = pos
	e.shift_pressed = shift
	e.ctrl_pressed = ctrl
	var bit := 1 << (int(btn) - 1)
	_mask = (_mask | bit) if down else (_mask & ~bit)
	e.button_mask = _mask
	Input.parse_input_event(e)

## Point + press + release. `target` is a Control (its centre) or a Vector2.
func click(target, btn: MouseButton = MOUSE_BUTTON_LEFT, shift := false, ctrl := false) -> void:
	var pos: Vector2 = center_of(target) if target is Control else Vector2(target)
	await point(pos)
	button_event(btn, true, pos, shift, ctrl)
	await frames(2)
	button_event(btn, false, pos, shift, ctrl)
	await frames(2)

func press(pos: Vector2, btn: MouseButton = MOUSE_BUTTON_LEFT) -> void:
	await point(pos)
	button_event(btn, true, pos)
	await frames(1)

func release(btn: MouseButton = MOUSE_BUTTON_LEFT) -> void:
	button_event(btn, false, last_pos)
	await frames(1)

## Hold a mouse button at pos for `sec` real seconds.
func hold(pos: Vector2, sec: float, btn: MouseButton = MOUSE_BUTTON_LEFT) -> void:
	await press(pos, btn)
	await wait(sec)
	await release(btn)

## Press at a, move in `steps` motion events to b, release.
func drag(a: Vector2, b: Vector2, btn: MouseButton = MOUSE_BUTTON_LEFT, steps := 8) -> void:
	await press(a, btn)
	for i in range(1, steps + 1):
		await point(a.lerp(b, float(i) / steps))
	await release(btn)

func wheel(pos: Vector2, up: bool, n := 1, ctrl := false) -> void:
	await point(pos)
	for i in n:
		var btn := MOUSE_BUTTON_WHEEL_UP if up else MOUSE_BUTTON_WHEEL_DOWN
		button_event(btn, true, pos, false, ctrl)
		button_event(btn, false, pos, false, ctrl)
		await frames(1)

func release_all_keys() -> void:
	for k in [KEY_W, KEY_A, KEY_S, KEY_D, KEY_CTRL, KEY_SHIFT]:
		key(k, false)
	if _mask & 1:
		button_event(MOUSE_BUTTON_LEFT, false, last_pos)
	if _mask & 2:
		button_event(MOUSE_BUTTON_RIGHT, false, last_pos)
	await frames(1)

# --- Game-specific helpers ---------------------------------------------------------------------

## True when any modal screen/menu is open (main's own notion).
func modal() -> bool:
	return main != null and bool(main._modal())

## Press Esc until no modal, building panel, map or pause menu is open (max n presses). True if clear.
func esc_clear(n := 6) -> bool:
	for i in n:
		if not _anything_open():
			return true
		await tap(KEY_ESCAPE)
		await frames(2)
	return not _anything_open()

func _anything_open() -> bool:
	if main == null:
		return false
	return bool(main._modal()) or main.hud.menu_open() or main.map_view.visible or main.selected_id != 0 \
		or (main.menu_bar != null and main.menu_bar.more_open())

## The visible Control that would take a click at `pos` (mouse_filter STOP, not a full-screen root), or null.
## Used to avoid clicking the world through a HUD panel.
func ui_at(pos: Vector2) -> Control:
	var vp := tree.root.get_visible_rect().size
	for n in tree.root.find_children("*", "Control", true, false):
		var c := n as Control
		if c == null or c.mouse_filter != Control.MOUSE_FILTER_STOP or not c.is_visible_in_tree():
			continue
		var r := rect_of(c)
		if r.size.x >= vp.x * 0.9 and r.size.y >= vp.y * 0.9:
			continue
		if r.has_point(pos):
			return c
	return null

## Clicks a menu-bar slot (1-based) by its node "Menu<i>".
func click_menu_slot(i: int) -> bool:
	var s := node("Menu%d" % i) as Control
	if s == null:
		return false
	await click(s)
	return true

# --- Lane qa1-tools (12-05): command mode, work areas, waypoints, on-screen points ------------------------------
# Add-only block. State is read from the game (main.command, main.sim.orders, main.sim.explore, main.wp_dialog,
# main.selection.menu); every action is real input.


static func _qa_defs():
	return load("res://sim/defs.gd")

## Screen point of tile t's centre if it is inside the viewport (minus `margin`) and no HUD control would take a
## click there, else null.
func world_point(t: Vector2i, margin := 24.0):
	var sp: Vector2 = main.tile_to_screen(t)
	if not tree.root.get_visible_rect().grow(-margin).has_point(sp) or ui_at(sp) != null:
		return null
	return sp

## Wheel over the nearest ScrollContainer ancestor of `c` until c's centre is inside the viewport (real input).
## True when it is (or already was).
func scroll_into_view(c: Control, max_steps := 30) -> bool:
	var vp := tree.root.get_visible_rect().grow(-4.0)
	if vp.has_point(center_of(c)):
		return true
	var sc: Node = c.get_parent()
	while sc != null and not (sc is ScrollContainer):
		sc = sc.get_parent()
	if sc == null:
		return false
	var spot: Vector2 = rect_of(sc as Control).intersection(vp).get_center()
	for i in max_steps:
		var down := center_of(c).y > vp.end.y
		await wheel(spot, not down, 1)
		await frames(2)
		if vp.has_point(center_of(c)):
			return true
	return false

## Command mode (game/command_mode.gd) is on.
func cmd_on() -> bool:
	return main != null and main.get("command") != null and main.command.is_active()

## Presses V until command mode is `on` (real key); leaving also waits out the camera glide. True when it is.
func cmd_set(on: bool) -> bool:
	if cmd_on() != on:
		await tap(KEY_V)
	var ok: bool = await until(func(): return cmd_on() == on, 2.0)
	await wait(0.6)                       # enter zoom (0.3 s) / glide back (0.4 s)
	return ok

## The armed area tool ("" none, else chop / mine / gather / clear).
func cmd_tool() -> String:
	return String(main.command.tool) if cmd_on() else ""

## The tool key for an area kind (Z chop, X mine, F gather, K clear).
static func tool_key(kind: String) -> Key:
	return {"chop": KEY_Z, "mine": KEY_X, "gather": KEY_F, "clear": KEY_K}.get(kind, KEY_NONE)

## Taps the kind's tool key until that tool is armed (or `kind` "" = the armed tool's key, putting it away).
func cmd_arm(kind: String) -> bool:
	if cmd_tool() == kind:
		return true
	var k := tool_key(kind if kind != "" else cmd_tool())
	if k == KEY_NONE:
		return false
	await tap(k)
	return await until(func(): return cmd_tool() == kind, 1.0)

## A w x h tile rect near `from` (square rings out to `radius`) holding >= `need` tiles that fit area kind `kind`
## (sim/orders.gd fits), outside every existing area, with both corners clickable on screen: [corner a, corner b]
## or [] when there is none.
func area_spot(kind: String, from: Vector2i, w := 3, h := 3, need := 2, radius := 28) -> Array:
	var D = _qa_defs()
	var O = load("res://sim/orders.gd")
	var c = main.sim.colony
	var ww: int = D.WORLD_W
	for r in range(2, radius + 1):
		for dy in range(-r, r + 1):
			for dx in range(-r, r + 1):
				if maxi(absi(dx), absi(dy)) != r:
					continue
				var a := Vector2i(posmod(from.x + dx, ww), from.y + dy)
				var b := Vector2i(posmod(a.x + w - 1, ww), a.y + h - 1)
				if a.y < 1 or b.y >= int(D.WORLD_H) - 1:
					continue
				var n := 0
				var clash := false
				for yy in range(a.y, a.y + h):
					for xx in range(a.x, a.x + w):
						if main.sim.orders.area_at(posmod(xx, ww), yy) != 0:
							clash = true
						elif O.fits(c, D.tkey(xx, yy), kind):
							n += 1
				if clash or n < need:
					continue
				if world_point(a) == null or world_point(b) == null:
					continue
				return [a, b]
	return []

## Area ids in the sim now.
func area_ids() -> Array:
	return main.sim.orders.areas.keys()

## Left drag from tile a to tile b (command mode, a tool armed = a work area). The new area's id, 0 if none appeared.
func area_drag(a: Vector2i, b: Vector2i) -> int:
	var before := area_ids()
	var newest := func() -> int:
		for id in main.sim.orders.areas:
			if not before.has(id):
				return int(id)
		return 0
	await drag(main.tile_to_screen(a), main.tile_to_screen(b))
	await until(func(): return newest.call() != 0, 3.0)
	return newest.call()

## The right-click area menu (ui/area_menu.gd) is open (for `aid` when aid != 0).
func area_menu_open(aid := 0) -> bool:
	var sel = main.get("selection")
	return sel != null and sel.menu_open() and (aid == 0 or int(sel._menu_area) == aid)

## Right click on area aid's middle tile; true when its menu opened for it.
func open_area_menu(aid: int) -> bool:
	var ar = main.sim.orders.areas.get(aid)
	if ar == null:
		return false
	var t := Vector2i(posmod(int(ar.x) + int(ar.w) / 2, int(_qa_defs().WORLD_W)), int(ar.y) + int(ar.h) / 2)
	await click(main.tile_to_screen(t), MOUSE_BUTTON_RIGHT)
	return await until(func(): return area_menu_open(aid), 2.0)

## A visible button on the open area menu by its text ("Remove", "Pause", "High", "Chop", ...), or null.
func area_menu_button(text: String) -> Button:
	var sel = main.get("selection")
	if sel == null or sel.menu == null:
		return null
	return button(text, sel.menu.root)

## The waypoint dialog (ui/waypoint_dialog.gd) is open.
func wp_open() -> bool:
	return main.get("wp_dialog") != null and main.wp_dialog.is_open()

## The first waypoint named `name` in the sim ({} if none).
func wp_find(name: String) -> Dictionary:
	for w in main.sim.explore.waypoints:
		if String(w.name) == name:
			return w
	return {}

## B, type `name` (the name box opens focused with its text selected), Enter. The new waypoint, {} if none appeared.
func wp_create(name: String) -> Dictionary:
	await tap(KEY_B)
	if not await until(wp_open, 2.0):
		return {}
	await frames(2)
	await type_text(name)
	await tap(KEY_ENTER)
	await until(func(): return not wp_find(name).is_empty(), 3.0)
	return wp_find(name)

## Opens the map centred on the hero (M, H; C centres on the colony home) and returns the screen point of waypoint
## id's pin (null if the map's own hit test does not find it there).
func wp_map_point(id: int):
	if not main.map_view.visible:
		await tap(KEY_M)
		await until(func(): return main.map_view.visible, 2.0)
	await tap(KEY_H)
	await frames(4)
	var w: Dictionary = main.sim.explore.waypoint(id)
	if w.is_empty():
		return null
	var mv = main.map_view
	var sp: Vector2 = mv.tile_pos_to_screen(float(w.x) + 0.5, float(w.y) + 0.5)
	if mv.has_method("_wp_px"):
		sp = mv.pin_rect(sp, float(mv._wp_px())).get_center()
	if mv.waypoint_at(sp) == id:
		return sp
	for oy in [-6, 0, 6, -12, 12]:
		for ox in [0, -6, 6]:
			if mv.waypoint_at(sp + Vector2(ox, oy)) == id:
				return sp + Vector2(ox, oy)
	return null
