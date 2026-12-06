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

func shot(name: String) -> String:
	await RenderingServer.frame_post_draw
	var img: Image = tree.root.get_texture().get_image()
	var fname := name.validate_filename() + ".png"
	if img != null and not img.is_empty():
		img.save_png(out.path_join(fname))
		shots.append(fname)
		say("SHOT", "%s %dx%d" % [fname, img.get_width(), img.get_height()])
	else:
		say("SHOT", "%s FAILED (no image: headless?)" % fname)
	return fname

## Window size: DisplayServer + root content size (the game has no stretch mode, so viewport px = window px).
func set_window(sz: Vector2i) -> void:
	DisplayServer.window_set_size(sz)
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
func point(pos: Vector2) -> void:
	var e := InputEventMouseMotion.new()
	e.position = pos
	e.global_position = pos
	e.relative = pos - last_pos
	e.button_mask = _mask
	last_pos = pos
	if DisplayServer.get_name() != "headless":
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
