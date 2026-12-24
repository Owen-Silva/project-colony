extends SceneTree
## towers-t3: a district of L5-L7 towers in the running game (main.tscn), seen the way a player sees it: V and WASD pan
## the free camera, F5 / the wheel zoom, U and the Cut-away button cut, Build mode's hand places, the real mouse hovers.
## Every frame of every pan and zoom step is checked: each tower with any part on screen is drawn, at its own level.
##
##   godot --path . --resolution 1280x720 --rendering-driver opengl3 -s tools/qa/towersqa.gd --no-title -- --out=shots --tag=1280x720
## Cloud: tools/qa/cloud_towersqa.sh (both sizes).
## Output: "TOWERSQA ROW <PASS|FAIL> | <what> | <should> | <got> | <shot>", then "TOWERSQA SUMMARY res=.. pass=.. fail=..
## errors=.. shots=..". Exit 0 when fail == 0 and errors == 0.
## Hooks (state set directly): every tech done, buildings raised through the sim's own upgrade path (L6 / L7 are locked
## in the game), the skyscrapers card started, hero and colonists moved behind a tower, the time of day.

class Errs extends Logger:
	var count := 0
	func _log_error(_f: String, file: String, line: int, code: String, why: String, _e: bool, kind: int,
			_bt: Array[ScriptBacktrace]) -> void:
		if kind == ERROR_TYPE_ERROR or kind == ERROR_TYPE_SCRIPT:
			count += 1
			print("TOWERSQA error: %s:%d: %s" % [file, line, why if why != "" else code])

const Defs = preload("res://sim/defs.gd")
const Commands = preload("res://sim/commands.gd")
const Levels = preload("res://sim/levels.gd")
const LevelsAtlas = preload("res://game/art/levels_atlas.gd")
const LevelsView = preload("res://game/levels_view.gd")
const LevelsLadder = preload("res://game/art/levels_ladder.gd")
const LV = preload("res://tests/test_levels_sim.gd")

const SEED := 7171
const KINDS := ["stone_house", "warehouse", "sawmill", "research_hut", "coal_generator", "bakery"]
const N := 40

var main
var s
var c
var v                         # game/colony_view.gd
var lvw                       # game/levels_view.gd
var fade
var towers: Array = []        # building dicts
var out := "shots"
var tag := "x"
var errs := Errs.new()
var npass := 0
var nfail := 0
var nshot := 0
var last_shot := ""
# the frame watch
var watching := false
var w_frames := 0
var w_roof := 0               # tower-frames with the roof on screen and the foot off it
var w_bad := {}               # "id key want" -> frames
var w_seen := 0               # most towers on screen at once
var w_worst := 0.0

func _initialize() -> void:
	OS.add_logger(errs)
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			out = a.substr(6)
		elif a.begins_with("--tag="):
			tag = a.substr(6)
	DirAccess.make_dir_recursive_absolute(out)
	main = load("res://main.tscn").instantiate()
	root.add_child(main)
	current_scene = main
	process_frame.connect(_watch)
	_run.call_deferred()

# --- Plumbing -----------------------------------------------------------------------------------------------------

func _frames(n: int) -> void:
	for i in n:
		await process_frame

func settle(sec := 0.4) -> void:
	await _frames(2)
	await create_timer(sec).timeout
	await _frames(2)

func check(ok: bool, what: String, should: String, got: String) -> void:
	if ok:
		npass += 1
	else:
		nfail += 1
	print("TOWERSQA ROW %s | %s | %s | %s | %s" % ["PASS" if ok else "FAIL", what, should, got.replace("\n", " / "), last_shot])

func shot(name: String) -> void:
	await _frames(3)
	var img: Image = root.get_texture().get_image()
	nshot += 1
	var p := out.path_join("towersqa_%02d_%s_%s.png" % [nshot, name, tag])
	img.save_png(p)
	last_shot = p.get_file()
	print("TOWERSQA SHOT %s %s" % [p, img.get_size()])

func hold(k: Key, down: bool) -> void:
	var e := InputEventKey.new()
	e.physical_keycode = k
	e.keycode = k
	e.pressed = down
	Input.parse_input_event(e)
	await process_frame

func key(k: Key) -> void:
	await hold(k, true)
	await hold(k, false)

## The real cursor (the fade reads the viewport's), moved the way the window system moves it.
func mouse(p: Vector2) -> void:
	Input.warp_mouse(p)
	var e := InputEventMouseMotion.new()
	e.position = p
	e.global_position = p
	Input.parse_input_event(e)
	await _frames(3)

func wheel(up: bool, p: Vector2) -> void:
	for down in [true, false]:
		var e := InputEventMouseButton.new()
		e.button_index = MOUSE_BUTTON_WHEEL_UP if up else MOUSE_BUTTON_WHEEL_DOWN
		e.pressed = down
		e.position = p
		e.global_position = p
		Input.parse_input_event(e)
		await process_frame

func idle_atlas(limit := 3000) -> int:
	for i in limit:
		if not lvw.atlas.busy():
			return i
		await process_frame
	return -1

func scr() -> Rect2:
	return v.get_canvas_transform().affine_inverse() * root.get_visible_rect()

func want(b) -> String:
	return LevelsAtlas.wanted(Levels.family(String(b.kind)), Levels.lv(b), String(b.kind))

## Every frame while watching: any tower with a part on screen is drawn whole and at its own level.
func _watch() -> void:
	if not watching:
		return
	w_frames += 1
	w_worst = maxf(w_worst, root.get_process_delta_time() * 1000.0)
	var r := scr()
	var seen := 0
	for b in towers:
		var e = v._bld.get(b.id)
		if e == null or e.s == null:
			w_bad["%d no sprite" % b.id] = int(w_bad.get("%d no sprite" % b.id, 0)) + 1
			continue
		var gb := Rect2(e.s.global_position + e.s.offset, e.s.get_rect().size)
		if not gb.intersects(r):
			continue
		seen += 1
		if e.s.global_position.y > r.end.y and gb.position.y < r.end.y:
			w_roof += 1
		if String(e.key) != want(b) or String(e.wt) != "" or not e.s.is_visible_in_tree():
			var k := "%d %s for %s" % [b.id, e.key, want(b)]
			w_bad[k] = int(w_bad.get(k, 0)) + 1
	w_seen = maxi(w_seen, seen)

func watch_on() -> void:
	w_frames = 0
	w_roof = 0
	w_worst = 0.0
	w_seen = 0
	w_bad = {}
	watching = true

func watch_off(what: String, roof: bool) -> void:
	watching = false
	check(w_frames > 0 and w_seen > 0 and w_bad.is_empty() and (w_roof > 0 or not roof), what,
		"every tower on screen drawn at its level every frame%s" % (", some by the roof alone" if roof else ""),
		"%d frames, up to %d towers at once, %d roof-only sightings, worst frame %.0f ms, wrong: %s" % [w_frames, w_seen, w_roof, w_worst, str(w_bad) if not w_bad.is_empty() else "none"])

func raise(b, to: int) -> void:
	var was: bool = c.tech.sandbox
	c.tech.sandbox = true         # hook: L6 and L7 are still locked in the game
	_raise(b, to)
	c.tech.sandbox = was

func _raise(b, to: int) -> void:
	while Levels.lv(b) < to:
		if Levels.needs_district(String(b.kind), Levels.lv(b) + 1):
			c.set_lv(b, Levels.lv(b) + 1)       # picture hook: the level 7 rule (a tower district) is not what this shows
			continue
		var e := Levels.apply_upgrade(c, Commands.upgrade(s.tick, int(b.id), Levels.lv(b) + 1))
		if e != "":
			print("TOWERSQA note: %s to L%d refused: %s" % [b.kind, Levels.lv(b) + 1, e])
			return
		Levels.finish_upgrade(c, b)

func put_hero(tile: Vector2i) -> void:
	s.enqueue(Commands.cheat(s.tick, "tp", [posmod(tile.x, Defs.WORLD_W), tile.y]))
	s.step()
	s.step()
	await settle()

func tallest() -> Dictionary:
	var best: Dictionary = towers[0]
	for b in towers:
		if v._bld[b.id].s.get_rect().size.y > v._bld[best.id].s.get_rect().size.y:
			best = b
	return best

# --- Run ----------------------------------------------------------------------------------------------------------

func _run() -> void:
	await _frames(30)
	var r: Array = LV._arena(SEED)
	s = r[0]
	c = r[1]
	c.tech.levels_switch_on()
	c.tech.sandbox = true
	c.tech.unlock_all(true)
	var home: Vector2i = c.home
	var lots: Array = []
	for gy in range(-12, 13):
		for gx in range(-12, 13):
			lots.append(Vector2i(gx * 4, gy * 4))
	lots.sort_custom(func(a, b): return a.length_squared() < b.length_squared() or (a.length_squared() == b.length_squared() and (a.y < b.y or (a.y == b.y and a.x < b.x))))
	for p: Vector2i in lots:
		if towers.size() >= N:
			break
		var kind: String = KINDS[towers.size() % KINDS.size()]
		var x := posmod(home.x + 14 + p.x, Defs.WORLD_W)
		if c.placement_error(kind, x, home.y + 10 + p.y) != "":
			continue
		var id: int = c.place(kind, x, home.y + 10 + p.y)
		if id == 0:
			continue
		c.debug_complete(id)
		raise(c.building(id), 5)
		towers.append(c.building(id))
	c.tech.done.erase("skyscrapers")
	c.tech.done.erase("arcologies")
	c.tech.sandbox = false   # the cards below must count: a sandbox opens every level
	main.prefs.path = "user://towersqa_prefs.cfg"
	DirAccess.remove_absolute(ProjectSettings.globalize_path(main.prefs.path))
	main._attach(s)
	if main.title != null and main.title.visible:
		main.title.visible = false
	if main.landing_laws != null and main.landing_laws.is_open():
		main.landing_laws.close()
	s.paused = true
	v = main.colony_view
	lvw = v.levels_view
	fade = lvw.fade
	s.day_time = Defs.NIGHT_START / 2
	await mouse(root.get_visible_rect().size * 0.5)
	await settle()
	await idle_atlas()
	check(towers.size() == N, "setup", "%d towers at L5" % N, "%d placed" % towers.size())
	await early_loading()
	c.tech.sandbox = true
	await pan_and_zoom("day")
	await hero_and_cursor()
	await people()
	await cut_away()
	await placing()
	s.day_time = Defs.NIGHT_START + (Defs.DAY_TICKS - Defs.NIGHT_START) / 2
	await settle(1.0)
	await pan_and_zoom("night")
	await whole_atlas()
	print("TOWERSQA SUMMARY res=%s pass=%d fail=%d errors=%d shots=%d" % [tag, npass, nfail, errs.count, nshot])
	quit(0 if nfail == 0 and errs.count == 0 else 1)

func _ready_names(l: int) -> int:
	var n := 0
	for k in KINDS:
		if v.art.has(LevelsAtlas.wanted(Levels.family(k), l, k)):
			n += 1
	return n

## Every L6 / L7 picture in the sheet.
func _tall_names() -> Array:
	var out: Array = v.art.levels.names().filter(func(n): return int(LevelsLadder.parse(n).get("lv", 0)) >= 6)
	out.sort()
	return out

## The L6 / L7 pictures the Build dock asks for: the level each family shows now (its highest unlocked one, never a
## locked one: lane ui-left 18), so none while L6 and L7 are locked.
func _dock_names() -> Array:
	var out: Array = []
	var dock = main.build_mode.dock
	for f in dock._fam_kinds:
		var l := int(dock._pick_lv[f])
		if l >= 6:
			var kind := String(dock._fam_pick[f])
			var n := LevelsAtlas.wanted(Levels.family(kind), l, kind)
			if not out.has(n):
				out.append(n)
	out.sort()
	return out

func early_loading() -> void:
	check(_ready_names(6) == 0, "before the card", "no L6 picture loaded", "%d of %d" % [_ready_names(6), KINDS.size()])
	# L6 and L7 are locked here, so neither the Build dock nor the early loading may have asked for one.
	var before := _tall_names()
	var dock := _dock_names()
	check(before.is_empty() and dock.is_empty(), "before the card", "no L6 / L7 picture in the sheet or shown by the Build dock", "sheet %s, dock %s" % [str(before), str(dock)])
	c.tech.current = "skyscrapers"
	var t0 := Time.get_ticks_msec()
	await _frames(8)
	var fr: int = await idle_atlas()
	var want: Array = []
	for k in KINDS:
		want.append(LevelsAtlas.wanted(Levels.family(k), 6, k))
	want.sort()
	var got := _tall_names().filter(func(n): return not before.has(n))
	check(got == want, "skyscrapers card started", "the L6 pictures of the district's kinds, nothing else",
		"added %s, %d frames, %d ms; ahead=%s" % [str(got), fr, Time.get_ticks_msec() - t0, str(LevelsView.ahead_levels(c.tech))])
	c.tech.current = ""
	c.tech.done["skyscrapers"] = true
	check(lvw.hints_shown == 0, "before the first L6", "no hint", str(lvw.hints_shown))
	watch_on()
	raise(towers[0], 6)
	await _frames(4)
	watch_off("first L6 finished", false)
	await shot("hint")
	check(lvw.hints_shown == 1 and String(main.hud.notice_text).contains(LevelsView.HINT_LINE) and main.hud.notice_box.is_visible_in_tree(),
		"hint", "the cut-away hint on screen", String(main.hud.notice_text))
	c.tech.done["arcologies"] = true
	await _frames(8)
	await idle_atlas()
	check(_ready_names(7) == KINDS.size(), "arcologies done", "every L7 picture loaded", "%d of %d" % [_ready_names(7), KINDS.size()])
	watch_on()
	for i in towers.size():
		raise(towers[i], 6 + i % 2)
	await settle()
	watch_off("the district raised to L6 / L7 at once", false)
	check(lvw.hints_shown == 1, "hint again", "never", str(lvw.hints_shown))
	print("TOWERSQA atlas %s, level sprites adopted %d" % [v.art.atlas.get_size(), lvw.atlas.adopted])

## Command mode off and on again puts the camera back on the hero: a pan never ends exactly where it began.
func recentre(z: float) -> void:
	await key(KEY_V)
	await settle(1.0)
	await key(KEY_V)
	await settle(1.0)
	main._set_zoom(z)
	await settle(0.6)

## V, then WASD until the towers left the screen and back, at each zoom; the wheel between zooms.
func pan_and_zoom(day: String) -> void:
	var mid := root.get_visible_rect().size * 0.5
	var b := tallest()
	await put_hero(Vector2i(int(b.x) + 1, int(b.y) + int(b.h) + 1))
	await mouse(mid)
	await key(KEY_V)
	await settle()
	check(main.command.is_active(), "%s, key V" % day, "command mode", str(main.command.is_active()))
	for z: float in [2.0, 1.0, 0.5, 0.25]:
		await recentre(z)
		if z == 2.0 or z == 0.5 or (z == 0.25):
			await shot("%s_z%s" % [day, str(z).replace(".", "")])
		watch_on()
		var roof_shot := false
		for k: Key in [KEY_W, KEY_D, KEY_S, KEY_A]:
			await hold(k, true)
			if not is_equal_approx(main.zoom, z):
				w_bad["zoom %s, not %s" % [str(main.zoom), str(z)]] = 1
			for i in (45 if z >= 1.0 else 20):
				await process_frame
				var e = v._bld[b.id]
				var r := scr()
				if z == 2.0 and not roof_shot and e.s.global_position.y > r.end.y + 40.0 and e.s.global_position.x > r.position.x + 60.0 \
						and e.s.global_position.x < r.end.x - 60.0:
					roof_shot = true
					await shot("%s_roof_only" % day)
			await hold(k, false)
			await settle(0.2)
		watch_off("%s, WASD pan at zoom %s" % [day, str(z)], z >= 1.0)
	await recentre(0.25)
	watch_on()
	for i in 6:
		await wheel(true, mid)
		await settle(0.25)
	watch_off("%s, wheel in from the farthest zoom to %.2f" % [day, main.zoom], false)
	await key(KEY_V)
	await settle(1.0)

func hero_and_cursor() -> void:
	main._set_zoom(2.0)
	var b := tallest()
	await put_hero(Vector2i(int(b.x) + 1, int(b.y) - 1))
	await mouse(Vector2(root.get_visible_rect().size.x - 4, root.get_visible_rect().size.y * 0.5))
	await settle()
	await shot("hero_behind")
	check(_faded(b) and v.hero_node.is_visible_in_tree(), "hero behind the tallest tower", "it opens round him", _fade_text(b))
	await beside(b)
	var before := _faded(b)
	var foot: Vector2 = v._bld[b.id].s.global_position
	var at: Vector2 = v.get_canvas_transform() * (foot + Vector2(0, -float(b.h) * Defs.TILE_PX - 40.0))
	await mouse(at)
	await settle()
	await shot("cursor_behind")
	check(not before and _faded(b), "mouse over the street behind it (hero in front)", "whole before, open under the mouse", "before=%s %s" % [str(before), _fade_text(b)])

## The hero stands in the open street right of the tower, so the street behind it is mid-screen, clear of the panels.
func beside(b) -> void:
	await put_hero(Vector2i(int(b.x) + int(b.w) + 1, int(b.y) - 1))
	await settle()

func _faded(b) -> bool:
	return v._bld[b.id].s.material != null

func _fade_text(b) -> String:
	return "fading=%s, %d towers, %d points" % [str(_faded(b)), fade.fading, fade.pts.size()]

func people() -> void:
	var b := tallest()
	await mouse(Vector2(root.get_visible_rect().size.x - 4, root.get_visible_rect().size.y * 0.5))
	await beside(b)
	var i := 0
	for a in c.agents:                       # hook: the colonists stand in the street behind it
		a.inside = false
		a.x = int(b.x) * Defs.SUB + Defs.SUB / 2 + (i % 3) * Defs.SUB
		a.y = (int(b.y) - 1) * Defs.SUB + Defs.SUB / 2 - (i / 3 % 2) * Defs.SUB
		if a.has("px"):
			a.px = a.x
			a.py = a.y
		i += 1
	await settle()
	var pp := 0
	for p in fade.pts:
		if p.z == 10.0 and p.w == 13.0:
			pp += 1
	await shot("people_behind")
	check(pp > 0 and pp <= fade.people and _faded(b), "%d colonists behind it" % i, "holes for at most %d" % fade.people, "%d holes; %s" % [pp, _fade_text(b)])

## Every level sprite of the game adopted: does the sheet still fit?
func whole_atlas() -> void:
	var asked := {}
	for k in Levels.FAMILY:
		for l in range(Levels.base_level(k), Levels.max_level(k) + 1):
			var n := LevelsAtlas.wanted(Levels.family(k), l, k)
			if n.begins_with("lv/"):
				asked[n] = true
				lvw.atlas.request(n)
	lvw.flush()
	await _frames(3)
	var no := asked.keys().filter(func(n): return not v.art.has(n))
	var h: int = v.art.atlas_image.get_height()
	check(no.is_empty() and h <= LevelsAtlas.MAX_H, "every level sprite adopted", "the sheet fits in %d" % LevelsAtlas.MAX_H,
		"%d sprites, sheet %s, missing %d %s" % [asked.size(), str(v.art.atlas_image.get_size()), no.size(), str(no.slice(0, 6))])

func cut_away() -> void:
	await key(KEY_V)
	await settle()
	var btn: Button = main.command.buttons.get("cut")
	await key(KEY_U)
	await settle()
	await shot("cut_key_u")
	check(fade.cut_on and fade.cut_count == towers.size() and btn.button_pressed, "key U", "all %d towers cut, button down" % towers.size(),
		"cut=%d button=%s" % [fade.cut_count, str(btn.button_pressed)])
	main._set_zoom(0.5)
	await settle()
	await shot("cut_zoomed_out")
	var at := btn.get_global_rect().get_center()
	await mouse(at)
	for down in [true, false]:               # a real click on the button
		var e := InputEventMouseButton.new()
		e.button_index = MOUSE_BUTTON_LEFT
		e.pressed = down
		e.position = at
		e.global_position = at
		Input.parse_input_event(e)
		await process_frame
	await settle()
	check(not fade.cut_on and fade.cut_count == 0 and not btn.button_pressed, "click Cut-away", "whole again, button up",
		"cut=%d button=%s" % [fade.cut_count, str(btn.button_pressed)])
	await key(KEY_V)
	await settle(1.0)

func placing() -> void:
	main._set_zoom(1.0)
	await key(KEY_1)
	await _frames(40)
	main._set_zoom(1.0)
	main.set_hand("stone_house")
	await mouse(root.get_visible_rect().size * Vector2(0.6, 0.5))
	await settle()
	await shot("placing")
	check(String(main.build_kind) != "" and v.ghost_kind != "" and fade.cut_count == towers.size(), "Build mode, a stone house in hand",
		"all towers cut while placing", "hand=%s ghost=%s cut=%d" % [main.build_kind, v.ghost_kind, fade.cut_count])
	await key(KEY_ESCAPE)
	await key(KEY_ESCAPE)
	await settle(1.0)
	check(String(main.build_kind) == "" and fade.cut_count == 0, "Esc, Esc", "hand dropped, towers whole", "hand=%s cut=%d" % [main.build_kind, fade.cut_count])
