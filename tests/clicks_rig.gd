extends RefCounted
## Lane v030-clicks: what tests/test_clicks_*.gd share. A real main.gd in a SubViewport of a real window's size, and real
## mouse events pushed through that viewport at the middle of a control (never the control's signal or the function).

const Defs = preload("res://sim/defs.gd")
const WorldStore = preload("res://game/world_store.gd")
const Commands = preload("res://sim/commands.gd")

## A main in its own viewport. `s` = the sim to play (null: the game main starts itself). titled = with the title screen.
static func main_at(t, tag: String, vp: Vector2i, s = null, titled := false):
	var sv := SubViewport.new()
	sv.size = vp
	sv.gui_disable_input = false
	t.root.add_child(sv)
	var m = load("res://game/main.gd").new()
	m.show_title = titled
	m.save_dir = t.tmp_dir + tag + "_saves/"
	m.worlds_dir = t.tmp_dir + tag + "_worlds/"
	m.quick_path = m.save_dir + "quick.json"
	if DirAccess.dir_exists_absolute(m.worlds_dir):
		WorldStore._remove_tree(m.worlds_dir)
	sv.add_child(m)
	if s != null:
		m._attach(s)
		m.set_hand("")
	settle(m)
	return m

static func done(m) -> void:
	m.playing = false
	m.get_parent().queue_free()

static func _sort(n: Node) -> void:
	if n is Container:
		n.notification(Container.NOTIFICATION_SORT_CHILDREN)
	for c in n.get_children():
		_sort(c)

## Containers sort at idle time and a headless test has none: scale and lay every one out now, parents first.
static func settle(m) -> void:
	for sc in m.find_children("ThemeScaler", "", true, false):
		sc._check()
	for i in 3:
		m._process(0.016)
		_sort(m)

static func click_at(vp: Viewport, at: Vector2, button := MOUSE_BUTTON_LEFT) -> void:
	var mv := InputEventMouseMotion.new()
	mv.position = at
	mv.global_position = at
	vp.push_input(mv, true)
	for down in [true, false]:
		var e := InputEventMouseButton.new()
		e.button_index = button
		e.pressed = down
		e.position = at
		e.global_position = at
		vp.push_input(e, true)

## A left click at the middle of `c`. False (and a failed check) when a player could not press it there.
static func press(t, m, c: Control, what: String) -> bool:
	settle(m)
	var vp: Viewport = m.get_viewport()
	var r: Rect2 = c.get_global_rect()
	var ok: bool = c.is_visible_in_tree() and r.size.x > 0.0 and r.size.y > 0.0 and vp.get_visible_rect().encloses(r)
	t.check(ok, "%s: shown and on the screen (%s, visible %s)" % [what, r, c.is_visible_in_tree()])
	if ok:
		click_at(vp, r.get_center())
	return ok

## A click on world tile `at`: the same events, at the tile's place on the screen.
static func click_tile(m, at: Vector2i, button := MOUSE_BUTTON_LEFT) -> void:
	var sp: Vector2 = m.tile_to_screen(at)
	m.mouse_override = sp
	click_at(m.get_viewport(), sp, button)

## The free tile nearest my hero for which ok.call(x, y) is true: in reach (8 tiles) and on the screen, clear of the
## cards at its edges. (-1, -1) = none.
static func spot_near(m, ok: Callable, lo := 2) -> Vector2i:
	var h: Vector2i = m.my_hero_tile()
	var r: Rect2 = Rect2(m.get_viewport().get_visible_rect()).grow_individual(-330, -90, -330, -110)
	for d in range(lo, 8):
		for dy in range(-d, d + 1):
			for dx in range(-d, d + 1):
				if maxi(absi(dx), absi(dy)) != d:
					continue
				var p := Vector2i(posmod(h.x + dx, Defs.WORLD_W), h.y + dy)
				if r.has_point(m.tile_to_screen(p)) and m.building_at(p) == 0 and ok.call(p.x, p.y):
					return p
	return Vector2i(-1, -1)

## Build `kind` finished near the hero. Its id, 0 (and a failed check) when there is no room.
static func built(t, m, kind: String) -> int:
	var c = m.my_colony()
	for i in Defs.RES_COUNT:
		c.stock[i] = maxi(int(c.stock[i]), 5000)
	var p := spot_near(m, func(x: int, y: int): return c.placement_error(kind, x, y) == "")
	var id: int = c.place(kind, p.x, p.y) if p.x >= 0 else 0
	t.check(id > 0, "a %s near the hero (%s)" % [kind, p])
	if id > 0:
		c.complete(c.building(id))
	return id

## One mouse button event (press or release) at a screen point: a hold is a press, frames, a release.
static func button(m, at: Vector2, down: bool, which := MOUSE_BUTTON_LEFT) -> void:
	m.mouse_override = at
	var e := InputEventMouseButton.new()
	e.button_index = which
	e.pressed = down
	e.position = at
	e.global_position = at
	m.get_viewport().push_input(e, true)

## A key pressed and let go through the viewport.
static func key(m, code: Key) -> void:
	for down in [true, false]:
		var e := InputEventKey.new()
		e.physical_keycode = code
		e.keycode = code
		e.pressed = down
		m.get_viewport().push_input(e, true)

static func frames(m, n: int, dt := 0.016) -> void:
	for i in n:
		m._process(dt)

## Everything researched (the tests are about clicks, not about what is unlocked).
static func unlock(m) -> void:
	m.sim.enqueue(Commands.cheat(m.sim.tick, "unlock_tech", ["all"]))
	m.sim.step()

## Build mode on with key 1, its zoom-out done.
static func build_mode(t, m) -> void:
	key(m, KEY_1)
	frames(m, 40)
	settle(m)
	t.check(m.build_mode.is_active(), "key 1 opens Build mode")

## The queued commands of one type (what the click really sent).
static func queued(m, type: String) -> Array:
	var out: Array = []
	for cmd in m.sim._queue:
		if String(cmd.get("type", "")) == type:
			out.append(cmd)
	return out

static func steps(m, n: int) -> void:
	for i in n:
		m.sim.step()
