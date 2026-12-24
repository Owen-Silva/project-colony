extends SceneTree
## Lane space-w2: the space map (ui/space_map.gd) with real input: mouse moves, clicks, double-clicks, the wheel,
## drags, Esc and right-click are pushed into the window, then the card's shown text is compared with what the galaxy
## itself says. Shots of both levels. The map is not wired into the game yet, so it opens on its own here.
##   godot --path . --resolution 1280x720 --rendering-driver opengl3 -s tools/qa/space_map_qa.gd -- --out=shots/1280x720
## Output: SPACEMAPSHOT <path>, SPACEMAP PASS|FAIL <what> | <got>, "SPACEMAP GATE OK|BAD pass=.. fail=.. errors=..".

const SpaceMap = preload("res://ui/space_map.gd")
const Galaxy = preload("res://sim/space/galaxy.gd")
const Params = preload("res://sim/space/planet_params.gd")
const PlanetRules = preload("res://sim/space/planet_rules.gd")
const AIR := 4                          # its row in Params.MOD_TEXT

class Errs extends Logger:
	var count := 0
	func _log_error(_f: String, file: String, line: int, code: String, why: String, _e: bool, kind: int,
			_bt: Array[ScriptBacktrace]) -> void:
		if kind == ERROR_TYPE_ERROR or kind == ERROR_TYPE_SCRIPT:
			count += 1
			print("SPACEMAP error %s:%d %s" % [file, line, why if why != "" else code])

const SEED := 777
const HOME_NAME := "Tessa"

var m
var g: Galaxy
var out := "shots"
var errs := Errs.new()
var npass := 0
var nfail := 0
var shut := 0

func _initialize() -> void:
	OS.add_logger(errs)
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			out = a.substr(6)
	DirAccess.make_dir_recursive_absolute(out)
	_run.call_deferred()

func _frames(n: int) -> void:
	for i in n:
		await process_frame

func check(ok: bool, what: String, got = "") -> void:
	if ok:
		npass += 1
	else:
		nfail += 1
	print("SPACEMAP %s %s | %s" % ["PASS" if ok else "FAIL", what, str(got).left(220)])

func shot(name: String) -> void:
	await _frames(3)
	await RenderingServer.frame_post_draw
	var p := "%s/%s.png" % [out, name]
	root.get_texture().get_image().save_png(p)
	print("SPACEMAPSHOT " + p)

func move(p: Vector2, held := false, rel := Vector2.ZERO) -> void:
	var e := InputEventMouseMotion.new()
	e.position = p
	e.global_position = p
	e.relative = rel
	e.button_mask = MOUSE_BUTTON_MASK_LEFT if held else 0
	root.push_input(e, true)

func button(p: Vector2, b: int, down: bool, twice := false) -> void:
	var e := InputEventMouseButton.new()
	e.position = p
	e.global_position = p
	e.button_index = b
	e.pressed = down
	e.double_click = twice
	root.push_input(e, true)

func click(p: Vector2, b := MOUSE_BUTTON_LEFT) -> void:
	move(p)
	button(p, b, true)
	button(p, b, false)
	await _frames(2)

func double_click(p: Vector2) -> void:
	await click(p)
	button(p, MOUSE_BUTTON_LEFT, true, true)
	button(p, MOUSE_BUTTON_LEFT, false)
	await _frames(2)

func wheel(p: Vector2, up: bool, n := 1) -> void:
	move(p)
	for i in n:
		button(p, MOUSE_BUTTON_WHEEL_UP if up else MOUSE_BUTTON_WHEEL_DOWN, true)
		button(p, MOUSE_BUTTON_WHEEL_UP if up else MOUSE_BUTTON_WHEEL_DOWN, false)
	await _frames(2)

func escape() -> void:
	for down in [true, false]:
		var e := InputEventKey.new()
		e.keycode = KEY_ESCAPE
		e.physical_keycode = KEY_ESCAPE
		e.pressed = down
		root.push_input(e, true)
	await _frames(2)

func middle(c: Control) -> Vector2:
	return c.get_global_rect().get_center()

## Everything the card shows, read from the labels on the screen.
func card_shown() -> Dictionary:
	var lines := []
	var kids: Array = m.card_grid.get_children()
	for i in range(0, kids.size(), 2):
		if kids[i].is_visible_in_tree():
			lines.append([kids[i].text, kids[i + 1].text])
	return {"title": m.card_title.text, "sub": m.card_sub.text, "lines": lines, "note": m.card_note.text if m.card_note.visible else ""}

func line(c: Dictionary, label: String) -> String:
	for l in c.lines:
		if l[0] == label:
			return l[1]
	return "(none)"

## Fits: panel in the window above the menu bar, map and card side by side, no label cut, no two names on the map touch.
func fits(what: String) -> void:
	await _frames(2)
	var vp := Rect2(Vector2.ZERO, root.get_visible_rect().size)
	var pr: Rect2 = m.panel.get_global_rect()
	check(vp.encloses(pr), what + ": panel inside the window", pr)
	var mr: Rect2 = m.map.get_global_rect()
	var cr: Rect2 = m.card_scroll.get_global_rect()
	check(pr.encloses(mr) and pr.encloses(cr) and not mr.intersects(cr), what + ": map and card apart, inside the panel", [mr, cr])
	var bad := []
	for l in m.root.find_children("*", "Label", true, false):
		if not l.is_visible_in_tree() or l.text == "":
			continue
		var r: Rect2 = l.get_global_rect()
		if r.position.x < pr.position.x or r.end.x > pr.end.x + 0.5:
			bad.append([l.text, r])
		var font: Font = l.get_theme_font("font")
		var fs: int = l.get_theme_font_size("font_size")
		if l.autowrap_mode == TextServer.AUTOWRAP_OFF:
			if font.get_string_size(l.text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x > r.size.x + 1.0:
				bad.append(["cut", l.text])
		else:
			for word in l.text.split(" "):
				if font.get_string_size(word, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x > r.size.x + 1.0:
					bad.append(["word cut", word])
	check(bad.is_empty(), what + ": every text fits", bad)
	var hits := 0
	for i in m.label_boxes.size():
		for j in i:
			hits += 1 if m.label_boxes[i].intersects(m.label_boxes[j]) else 0
	check(hits == 0, what + ": names on the map do not overlap", "%d names" % m.label_boxes.size())
	if m.level_system < 0:
		check(covered().is_empty(), what + ": no name covers a star", covered())
	var over: float = m.card.size.y - m.card_scroll.size.y
	print("SPACEMAP INFO %s: card %s" % [what, "fits" if over <= 0.0 else "scrolls by %d px" % over])

## Stars whose middle is under a name.
func covered() -> Array:
	var out := []
	for it in m._items:
		for box: Rect2 in m.label_boxes:
			if box.has_point(m._at(it.pos)):
				out.append(it.id)
	return out

func all_known() -> Dictionary:
	var k := {"systems": {}, "bodies": {}}
	for sys in g.size:
		k.systems[sys] = true
		for id in g.body_ids(sys):
			k.bodies[id] = true
	return k

## What a player some way in might know: home fully, a dozen stars charted, a few worlds in them.
func some_known() -> Dictionary:
	var k := {"systems": {}, "bodies": {}}
	for id in g.body_ids(0):
		k.bodies[id] = true
	var near := range(g.size)
	near.sort_custom(func(a, b): return g.system_pos(a).distance_squared_to(g.system_pos(0)) < g.system_pos(b).distance_squared_to(g.system_pos(0)))
	for i in 14:
		k.systems[near[i]] = true
		for id in g.body_ids(near[i]):
			if i < 6 and id % 3 == 0:
				k.bodies[id] = true
	return k

func _run() -> void:
	g = Galaxy.new(SEED, Galaxy.NORMAL)
	m = SpaceMap.new()
	m.closed.connect(func(): shut += 1)
	var bg := ColorRect.new()               # stands in for the game behind the panel
	bg.color = Color("#7fa35a")
	bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	root.add_child(bg)
	root.add_child(m)
	await _frames(3)
	var full := all_known()
	var part := some_known()

	# ---- galaxy level
	m.open(g, part, HOME_NAME)
	await fits("galaxy")
	await shot("1_galaxy")
	var star := -1                          # a charted star, and one nothing is known about
	var dark := -1
	for sys in range(1, g.size):
		if star < 0 and part.systems.has(sys):
			star = sys
		if dark < 0 and not part.systems.has(sys) and SpaceMap.known_bodies(g, part, sys).is_empty():
			dark = sys
	await click(m.screen_pos(star))
	var c := card_shown()
	check(m.selected == star, "click picks the star under the mouse", [m.selected, star])
	check(c.title == g.system_name(star) and c.sub == Galaxy.STAR_TEXT[g.system(star).star], "charted star: name and class", c)
	check(line(c, "Planets") == str(g.system(star).planets), "charted star: planet count", c)
	await shot("1b_galaxy_star_picked")
	await click(m.screen_pos(dark))
	c = card_shown()
	check(m.selected == dark and c.title == "Unknown star" and c.sub == "Not scanned yet" and c.lines.is_empty(), "unknown star: nothing but that", c)
	check(not str(c).contains(g.system_name(dark)), "unknown star: its name is not on the card", g.system_name(dark))
	var wrong := 0
	var hid := []
	for sys in g.size:                      # every star can be clicked at the first zoom
		await click(m.screen_pos(sys))
		if m.selected != sys or card_shown() != SpaceMap.system_card(g, part, sys):
			wrong += 1
		await _frames(1)
		if not covered().is_empty():
			hid.append([sys, covered()])
	check(wrong == 0, "all 100 stars: click picks it and the card matches", "%d wrong" % wrong)
	check(hid.is_empty(), "all 100 stars: no name covers a star while one is picked", hid)
	var before: Vector2 = m.screen_pos(star)
	move(before)
	await wheel(before, true, 2)
	check(m.zoom_step == 2 and m.screen_pos(star).distance_to(before) <= 4.0 * m._k(), "wheel up zooms in round the cursor", [before, m.screen_pos(star)])
	await fits("galaxy zoomed")
	await shot("2_galaxy_zoomed")
	var mid := middle(m.map)
	var pan0: Vector2 = m.pan
	var kept: int = m.selected
	button(mid, MOUSE_BUTTON_LEFT, true)
	for i in 4:
		move(mid + Vector2(15, 10) * (i + 1), true, Vector2(15, 10))
	button(mid + Vector2(60, 40), MOUSE_BUTTON_LEFT, false)
	await _frames(2)
	check(m.pan != pan0 and m.selected == kept, "a drag moves the view and picks nothing", [pan0, m.pan])
	await wheel(mid, false, 6)
	check(m.zoom_step == 0 and m.pan == Vector2.ZERO, "wheel down goes back to the whole galaxy", [m.zoom_step, m.pan])

	# ---- in and out
	await double_click(m.screen_pos(0))
	check(m.level_system == 0, "double-click opens the system", m.level_system)
	await escape()
	check(m.is_open() and m.level_system == -1 and m.selected == 0, "Esc: back to the galaxy, still open", m.level_system)
	await click(m.screen_pos(0))
	await click(middle(m.open_btn))
	check(m.level_system == 0, "Open system button", m.level_system)
	await click(mid, MOUSE_BUTTON_RIGHT)
	check(m.is_open() and m.level_system == -1, "right-click: back to the galaxy", m.level_system)
	await escape()
	check(not m.is_open() and shut == 1, "Esc on the galaxy closes the screen", shut)
	m.open(g, part, HOME_NAME)
	await _frames(2)
	await click(middle(m.card_scroll), MOUSE_BUTTON_RIGHT)
	check(not m.is_open() and shut == 2, "right-click over the card closes it too", shut)
	m.open(g, full, HOME_NAME)
	await double_click(m.screen_pos(0))
	await click(middle(m.back_btn))
	check(m.is_open() and m.level_system == -1, "Back button", m.level_system)

	# ---- home system, all known
	await double_click(m.screen_pos(0))
	c = card_shown()
	check(c.title == HOME_NAME and c.sub == Galaxy.KIND_TEXT[g.body(0).kind], "home planet is picked first", c)
	check(line(c, "Biomes") == Params.biome_text(g.body(0).params), "home biomes match the galaxy", c)
	await fits("home system")
	await shot("3_home_all_known")
	await _every_world("home, all known", full, 0)

	# ---- home system, mostly unscanned: nothing leaks
	var little := {"systems": {0: true}, "bodies": {}}
	m.open(g, little, HOME_NAME)
	await _frames(2)
	await double_click(m.screen_pos(0))
	var grey := -1
	for id in g.body_ids(0):
		if id > 0 and g.body(id).parent < 0:
			grey = id
			break
	await click(m.screen_pos(grey))
	c = card_shown()
	check(c == {"title": "Unknown planet", "sub": "Not scanned yet", "lines": [], "note": "Scan this world to learn what it is."}, "unscanned planet: the plain card", c)
	var words := [g.body_name(grey, HOME_NAME), Galaxy.KIND_TEXT[g.body(grey).kind], Galaxy.SIZE_TEXT[g.body(grey).size]]
	for w in words:
		check(not str(c).contains(w), "unscanned planet: no \"%s\" on the card" % w)
	var pics := {}
	for id in g.body_ids(0):
		if id > 0 and g.body(id).parent < 0:
			await click(m.screen_pos(id))
			pics[m.card_pic.texture.get_rid()] = true
	check(pics.size() == 1, "all unscanned planets share one grey picture", pics.size())
	await _every_world("home, mostly unscanned", little, 0)
	await click(m.screen_pos(grey))
	await fits("home unscanned")
	await shot("4_home_mostly_unscanned")

	# ---- a gas giant with moons
	var gas := -1
	for sys in range(1, g.size):
		for id in g.body_ids(sys):
			var b := g.body(id)
			if b.kind == Galaxy.Kind.GAS and b.moons >= 3 and (gas < 0 or (b.rings == 1 and g.body(gas).rings == 0)):
				gas = id
	m.open(g, full, HOME_NAME)
	await _frames(2)
	await double_click(m.screen_pos(Galaxy.system_of(gas)))
	await click(m.screen_pos(gas))
	c = card_shown()
	check(c.title == g.body_name(gas) and c.sub == "Gas giant" and line(c, "Moons") == str(g.body(gas).moons), "gas giant card", c)
	await fits("gas giant")
	await shot("5_gas_giant")
	await wheel(m.screen_pos(gas), true, 3)
	check(m.zoom_step == 3, "wheel zooms the system too", m.zoom_step)
	await shot("5b_gas_giant_zoomed")
	await wheel(m.screen_pos(gas), false, 4)
	await _every_world("gas giant's system", full, Galaxy.system_of(gas))

	# ---- a toxic planet: its Air line is the longest on any card and wraps
	var bad_air := -1
	for sys in g.size:
		for id in g.body_ids(sys):
			var b := g.body(id)
			if bad_air < 0 and b.landable and int(b.parent) < 0 and PlanetRules.of_mods(b.params.mods).air == PlanetRules.TOXIC:
				bad_air = id
	check(bad_air >= 0, "there is a toxic planet", bad_air)
	if bad_air >= 0:
		m.open(g, full, HOME_NAME)
		await _frames(2)
		await double_click(m.screen_pos(Galaxy.system_of(bad_air)))
		await click(m.screen_pos(bad_air))
		c = card_shown()
		check(c.title == g.body_name(bad_air) and line(c, "Air") == Params.MOD_TEXT[AIR][PlanetRules.TOXIC], "toxic planet: the card says the whole Air line", c)
		await fits("toxic planet")
		await shot("5c_toxic_air")
		for l: Label in m.card_grid.get_children():
			if l.is_visible_in_tree() and l.text == line(c, "Air"):
				m.card_scroll.ensure_control_visible(l)
				await _frames(2)
				check(l.get_line_count() > 1 and l.get_visible_line_count() == l.get_line_count(), "toxic planet: the Air line wraps and all of it shows",
					"%d lines, %d shown, %s" % [l.get_line_count(), l.get_visible_line_count(), l.get_global_rect()])
				check(m.card_scroll.get_global_rect().encloses(l.get_global_rect()), "toxic planet: the Air line can be scrolled into view", m.card_scroll.scroll_vertical)
		await shot("5d_toxic_air_line")

	# ---- the fullest system, and an uncharted one with a single scanned world
	var big := 1
	for sys in range(1, g.size):
		if g.system(sys).planets > g.system(big).planets:
			big = sys
	await escape()
	await double_click(m.screen_pos(big))
	await fits("fullest system")
	await _every_world("fullest system", full, big)
	await shot("6_fullest_system")
	var one := {"systems": {}, "bodies": {Galaxy.body_id(big, 1): true}}
	m.open(g, one, HOME_NAME)
	await _frames(2)
	await double_click(m.screen_pos(big))
	check(m._items.size() == 1, "uncharted star: only the scanned world shows", m._items.size())
	await fits("one world known")
	await shot("7_uncharted_one_world")
	m.close()
	await _frames(3)
	print("SPACEMAP GATE %s pass=%d fail=%d errors=%d" % ["OK" if nfail == 0 and errs.count == 0 else "BAD", npass, nfail, errs.count])
	quit(0 if nfail == 0 and errs.count == 0 else 1)

## Click every world the level shows: each is picked and the card on the screen is the galaxy's answer for it.
func _every_world(what: String, k: Dictionary, sys: int) -> void:
	var ids := SpaceMap.shown_bodies(g, k, sys)
	var wrong := []
	for id in ids:
		await click(m.screen_pos(id))
		var c := card_shown()
		var ok: bool = m.selected == id
		if SpaceMap.body_known(k, id):
			var b := g.body(id)
			ok = ok and c.title == g.body_name(id, HOME_NAME) and c.sub == Galaxy.KIND_TEXT[b.kind] and line(c, "Size") == Galaxy.SIZE_TEXT[b.size]
			for l in Params.lines(b.params):
				ok = ok and (line(c, l[0]) == l[1] or SpaceMap.NOT_SHOWN.has(l[0]) or (b.kind == Galaxy.Kind.GAS and SpaceMap.NOT_FOR_GAS.has(l[0])) \
					or (id == Galaxy.HOME and SpaceMap.NOT_FOR_HOME.has(l[0])))
		else:
			ok = ok and c.sub == "Not scanned yet" and c.lines.is_empty()
		if not ok:
			wrong.append([id, m.selected, c.title])
	check(wrong.is_empty(), "%s: all %d worlds picked by a click, card = galaxy" % [what, ids.size()], wrong)
