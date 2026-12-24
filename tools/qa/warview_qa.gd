extends SceneTree
## lane war-l2: a civ's soldiers as the player sees them, in the real game (main.tscn): the tents at their town, the column
## by day, at night and in the rain, the alarm when they arrive, the Raids tab while they arm / march / attack / go home,
## and the map's hover line. The world is a new game moved past the new-colony shield; one civ is angered through the
## diplomacy's own grudge and then everything (warning, arming, march, arrival, way home) is the sim's own doing
## (tests/test_civ_war.gd's helpers move the clock). The hero is put where the picture is, so the ground is seen live.
## The Army screen is opened by a real click on the menu bar and a real click on the Raids tab.
## Judge by "WARVIEW SUMMARY checks=N fail=0", no SCRIPT ERROR; then LOOK at the shots. Run: tools/cloud_warview_qa.sh.

const SIZES := [Vector2i(1280, 720), Vector2i(1920, 1080)]
const Defs = preload("res://sim/defs.gd")
const CivWar = preload("res://sim/civs/civ_war.gd")
const Raids = preload("res://sim/army/raids.gd")
const AD = preload("res://sim/army/army_defs.gd")
const ArmyScreen = preload("res://ui/army_screen.gd")
const CivHosts = preload("res://game/civ_hosts.gd")
const Commands = preload("res://sim/commands.gd")
const TW = preload("res://tests/test_civ_war.gd")
const St = CivWar.St
const DAY := Defs.DAY_TICKS
const NOON := Defs.DAY_TICKS * 3 / 10
const NIGHT := Defs.DAY_TICKS * 85 / 100

class Errs extends Logger:
	var count := 0
	func _log_error(_f: String, file: String, line: int, code: String, why: String, _e: bool, kind: int,
			_bt: Array[ScriptBacktrace]) -> void:
		if kind == ERROR_TYPE_ERROR or kind == ERROR_TYPE_SCRIPT:
			count += 1
			print("WARVIEW error: %s:%d: %s" % [file, line, why if why != "" else code])

var main
var s
var cid := -1
var out := "shots"
var errs := Errs.new()
var checks := 0
var fails := 0
var nshot := 0

func _initialize() -> void:
	OS.add_logger(errs)
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			out = a.substr(6)
	DirAccess.make_dir_recursive_absolute(out)
	main = load("res://main.tscn").instantiate()
	root.add_child(main)
	_run.call_deferred()

## The helpers of tests/test_civ_war.gd report through this.
func check(ok: bool, what: String) -> void:
	checks += 1
	fails += int(not ok)
	print("WARVIEW %s %s" % ["PASS" if ok else "FAIL", what.replace("\n", " / ")])

func _wait(sec: float) -> void:
	await create_timer(sec).timeout
	await process_frame

func _size(z: Vector2i) -> void:
	root.get_window().size = z
	await _wait(0.4)

func _shot(name: String) -> void:
	await process_frame
	await RenderingServer.frame_post_draw
	var img: Image = root.get_texture().get_image()
	nshot += 1
	var p := out.path_join("war_%02d_%s_%d.png" % [nshot, name, img.get_height()])
	img.save_png(p)
	print("WARVIEW SHOT %s tick %d" % [p, s.tick])

func _click(cn: Control) -> void:
	var at: Vector2 = cn.get_global_transform_with_canvas() * (cn.size * 0.5)
	main.mouse_override = at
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
		e.button_mask = MOUSE_BUTTON_MASK_LEFT if down else 0
		root.push_input(e, true)
		await process_frame
	main.mouse_override = null

## The hero (whose eyes see the ground live) on dry ground near tile (x, y), at least `off` tiles from it.
func _hero_to(x: int, y: int, off := 0) -> void:
	var c = s.colony
	for r in range(off, off + 40):
		for oy in range(-r, r + 1):
			for ox in range(-r, r + 1):
				if maxi(absi(ox), absi(oy)) == r and y + oy > 2 and y + oy < Defs.WORLD_H - 2 and c.world.passable(posmod(x + ox, Defs.WORLD_W), y + oy):
					s.hero_x = posmod(x + ox, Defs.WORLD_W) * Defs.SUB + Defs.SUB / 2   # the acting hero lives on the sim
					s.hero_y = (y + oy) * Defs.SUB + Defs.SUB / 2
					s.prev_x = s.hero_x
					s.prev_y = s.hero_y
					s.hero_hp = Defs.HERO_HP
					s.players[int(main.me)].explore.reveal_now(s)
					print("WARVIEW hero at %d,%d for %d,%d" % [posmod(x + ox, Defs.WORLD_W), y + oy, x, y])
					return

## Dry pictures: Hard sends storms, only the rain picture wants one.
func _dry() -> void:
	s.storm_t = 0
	s.storm_next = 1 << 40

## The words of the alarm (and its arrow, when `arrow`) lie on no panel, pin or map.
func _arrow_clear(name: String, arrow := true) -> void:
	await _wait(0.4)
	var v = main.army_view
	var own: Array = v._cue_hud.slice(v._cue_taken)
	var hit := ""
	for r: Rect2 in own:
		for q: Rect2 in v._cue_hud.slice(0, v._cue_taken):
			if q.intersects(r):
				hit += " %s on %s" % [r, q]
		if not root.get_visible_rect().encloses(r):
			hit += " %s off the screen" % r
	check((own.size() == 2 or (not arrow and own.size() == 1)) and hit == "",
		"%s: %s clear of %d panels%s, drawn in %d us" % [name, "an arrow and words" if own.size() == 2 else "words", v._cue_taken, hit, v.cue_usec])

func _host() -> Dictionary:
	return s.civ_war.host_info(cid)

func _along(h: Dictionary, f: float) -> Vector2i:
	return Vector2i(posmod(int(h["from"][0]) + roundi(Defs.wrap_dx(int(h.edge[0]), int(h["from"][0])) * f), Defs.WORLD_W),
		int(h["from"][1]) + roundi((int(h.edge[1]) - int(h["from"][1])) * f))

## The middle of the civ's soldiers that stand in the world now.
func _units() -> Vector2i:
	var a = s.army
	var at := Vector2.ZERO
	var x0 := 0
	var n := 0
	for u in int(a.n):
		if int(a.state[u]) != AD.St.FREE and int(a.faction[u]) == AD.Faction.CIV_FIRST + cid:
			if n == 0:
				x0 = int(a.x[u])
			at += Vector2(Defs.wrap_dx(int(a.x[u]) / Defs.SUB, x0 / Defs.SUB), int(a.y[u]) / Defs.SUB)
			n += 1
	print("WARVIEW soldiers in the world: %d" % n)
	return Vector2i(posmod(x0 / Defs.SUB + roundi(at.x / maxi(n, 1)), Defs.WORLD_W), roundi(at.y / maxi(n, 1)))

## The view's own state: how many figures and tents it draws.
func _seen(what: String, figs: bool, tents: bool) -> void:
	var v = main.army_view
	var n := 0
	for i in v._mvis.size():
		n += int(v._mvis[i])
	var tn := 0
	for d in v._hdraw:
		tn += 1 if d >= 0 else 0
	check((n > 0) == figs and (tn > 0) == tents, "%s: %d figures, %d camps%s" % [what, n, tn, "" if v._hosts.is_empty() else ", '%s'" % v._hosts[0].label])

func _raids_tab(name: String, words: String) -> void:
	for z in SIZES:
		await _size(z)
		await _click(main.menu_bar.slots[main.menus.slot_of("army")])
		await _wait(0.4)
		check(main.army_screen.is_open(), "%s: the menu bar's Army button opens the screen" % name)
		await _click(main.army_screen.tab_buttons[ArmyScreen.T_RAIDS])
		await _wait(0.5)
		check(main.army_screen.tab == ArmyScreen.T_RAIDS, "%s: the Raids tab opens" % name)
		var row = main.army_screen.body.find_child("Host_%d" % cid, true, false)
		var txt := ""
		if row != null:
			for l in row.find_children("*", "Label", true, false):
				txt += l.text + " | "
		check(txt.contains(words), "%s: '%s' in the row: %s" % [name, words, txt])
		await _shot("raids_" + name)
		await _click(main.menu_bar.slots[main.menus.slot_of("army")])
		await _wait(0.2)
		check(not main.army_screen.is_open(), "%s: and closes it" % name)

func _run() -> void:
	await _wait(3.0)
	s = main.sim
	if main.get("landing_laws") != null and main.landing_laws.is_open():
		main.landing_laws.close()
	var sh = main.get("hud_survival")
	if sh != null and sh.has_method("close_help"):
		sh.close_help()
	for k in s.civs.civ_ids():
		if s.civ_war._reachable(s, k, 0) and s.civs.life.alive(k) and s.civ_war._edge(s, k, 0).x >= 0:
			cid = k
			break
	if cid < 0:
		print("WARVIEW NO CIV in reach with this seed")
		quit(3)
		return
	s.players[0].trade.meet(s, cid, "explored")
	for i in Defs.RES_COUNT:                      # something to take, but no STORAGE FULL banner over the picture
		s.colony.stock[i] = maxi(4, s.colony.capacity() * 5 / 10 / Defs.RES_COUNT)
	s.difficulty = Defs.Difficulty.HARD           # the biggest host (60) is what the pictures and the cost are about
	s.tick = Raids.PROTECTION_TICKS + 5 * DAY
	s.civs.advance_to(s.tick, s.colony)
	s.raids.set_colony(0, s.colony.home.x, s.colony.home.y, 100, 0, 0, false)
	s.raids._next_event = 1 << 50
	_dry()
	var gc = main.get_node_or_null(^"GoalCards")  # the goal column is not what these pictures are about
	if gc != null:
		gc.visible = false
	TW._rich(s, cid)
	s.civs.life.civ[cid].ad = 2500000
	s.civs.life.civ[cid].tech = maxi(s.civs.life.civ[cid].tech, 2)
	print("WARVIEW civ %d '%s' of seed %d, home %s, unlocked %s" % [cid, s.players[0].trade.civ_name(s, cid), s.seed, s.colony.home,
		main.menus.is_unlocked(main.menus.slot_of("army"))])
	TW._anger(s, cid)
	check(TW._go(self, s, s.tick + 12 * DAY, cid, St.MUSTER), "the civ arms")
	await _wait(0.5)
	var h := _host()
	print("WARVIEW host %s" % h)
	await _raids_tab("arming", "Arming, marches in")
	# tents at their town
	s.day_time = NOON
	_hero_to(int(h["from"][0]), int(h["from"][1]), 3)
	await _wait(3.0)
	var cp: Vector2i = main.army_view._hosts[0].camp if not main.army_view._hosts.is_empty() else Vector2i(int(h["from"][0]), int(h["from"][1]))
	print("WARVIEW camp %s, town %s" % [cp, h["from"]])
	_hero_to(cp.x, cp.y + 3, 0)
	await _wait(4.0)
	for z in SIZES:
		await _size(z)
		_seen("tents", true, true)
		await _shot("tents_day")
	s.day_time = NIGHT
	await _wait(1.0)
	await _shot("tents_night")
	s.day_time = NOON
	# the map: hover the town
	main.menus.press(main.menus.slot_of("map"))
	await _wait(0.5)
	var mv = main.map_view
	for z in SIZES:
		await _size(z)
		mv.center_on(int(h["from"][0]) + 0.5, int(h["from"][1]) + 0.5)
		mv.set_zoom_index(5)
		await _wait(1.0)
		mv.civ_hover_override = mv.tile_pos_to_screen(int(h["from"][0]) + 0.5, int(h["from"][1]) + 0.5)
		await _wait(0.5)
		var tip: String = mv.civ_tip_text()
		var want := "About %d could fight." % CivHosts.rough(int(s.civ_war.strength_of(cid).soldiers))
		check(tip.contains(want), "hover: '%s' has '%s'" % [tip, want])
		await _shot("map_hover")
	mv.civ_hover_override = null
	main.menus.press(main.menus.slot_of("map"))
	# on the road
	check(TW._go(self, s, s.tick + 5 * DAY, cid, St.MARCH), "they march")
	h = _host()
	var mid := (int(h.launch) + int(h.arrive)) / 2
	s.tick = mid
	s.day_time = NOON
	var p := _along(h, 0.5)
	_hero_to(p.x, p.y + 2, 0)
	await _wait(4.0)
	for z in SIZES:
		await _size(z)
		s.tick = mid
		await _wait(0.7)
		_seen("column by day", true, false)
		await _arrow_clear("column", false)
		await _shot("column_day")
	s.day_time = NIGHT
	await _wait(1.0)
	for z in SIZES:
		await _size(z)
		s.tick = mid
		await _wait(0.7)
		_seen("column at night", true, false)
		await _shot("column_night")
	s.day_time = NOON
	s.debug_storm(1500)
	await _wait(3.0)
	s.tick = mid
	await _wait(0.7)
	_seen("column in the rain", true, false)
	await _shot("column_rain")
	_dry()
	_perf(h)
	await _frames(h)
	# at home while they come: the arrow at the edge of the screen
	_hero_to(s.colony.home.x, s.colony.home.y, 2)
	await _wait(3.0)
	for z in SIZES:
		await _size(z)
		await _arrow_clear("alarm_far")
		await _shot("alarm_far")
	await _raids_tab("marching", "On the march, arrives in")
	await _peace()
	# they arrive
	check(TW._go(self, s, s.tick + 5 * DAY, cid, St.HERE), "they arrive")
	h = _host()
	s.day_time = NOON
	_hero_to(int(h.edge[0]), int(h.edge[1]), 3)
	await _wait(12.0)                             # they walk out of the trees
	for z in SIZES:
		await _size(z)
		var at := _units()
		_hero_to(at.x, at.y + 3, 0)
		await _wait(1.5)
		_seen("arrival", false, false)
		await _arrow_clear("arrival", false)
		await _shot("arrival")
	await _raids_tab("attacking", "Attacking now")
	s.paused = true                               # they stay a few game minutes only: hold the clock for these pictures
	await _banner()
	var far := _units()                           # and with the soldiers out of the picture, below it: the arrow keeps off the bars
	_hero_to(far.x, maxi(3, far.y - 40), 0)
	await _wait(2.0)
	for z in SIZES:
		await _size(z)
		await _arrow_clear("alarm_below")
		await _shot("alarm_below")
	s.paused = false
	# home again
	check(TW._go(self, s, s.tick + 5 * DAY, cid, St.HOME), "they go home")
	h = _host()
	print("WARVIEW home %s" % h)
	await _raids_tab("going_home", "On the way home, back in")
	mid = (int(h.since) + int(h.arrive)) / 2
	p = _along(h, 0.5)
	_hero_to(p.x, p.y + 2, 0)
	s.tick = mid
	s.day_time = NOON
	await _wait(4.0)
	for z in SIZES:
		await _size(z)
		s.tick = mid
		await _wait(0.7)
		_seen("going home", true, false)
		await _arrow_clear("home", false)
		await _shot("home_day")
	check(TW._go(self, s, s.tick + 5 * DAY, cid, St.REST), "they are home")
	await _wait(1.0)
	_seen("all over", false, false)
	# a bandit camp beside the hero: its drawing shares the tent, the fire and the banner with the civ's camp
	_hero_to(s.colony.home.x + 30, s.colony.home.y, 0)
	s.raids.add_camp(s.hero_x / Defs.SUB, s.hero_y / Defs.SUB - 3, 0, s.tick)
	s.day_time = NOON
	_dry()
	await _wait(2.0)
	await _shot("bandit_camp")
	await _map_keys()
	check(errs.count == 0, "%d errors printed" % errs.count)
	print("WARVIEW SUMMARY checks=%d fail=%d shots=%d" % [checks, fails, nshot])
	quit(0 if fails == 0 else 1)

## map-1222 row 23: the card that says whose army is here, and its Show button (seen from my town, soldiers far off).
func _banner() -> void:
	for z in SIZES:
		await _size(z)
		main.command.leave(true)
		_hero_to(s.colony.home.x, s.colony.home.y, 1)
		main.hud.toast("Bandits from the camp in the north-east carried off 40 goods.")
		await _wait(1.0)
		var box = main.hud.army_banner
		check(box.visible and box.col.get_child_count() == 1, "the army's card is up")
		if not box.visible:
			continue
		var h := _host()
		var txt: String = box.col.get_child(0).get_node("Words").text
		var away := Defs.tile_dist(box.spot(s, h), s.colony.home)
		var where: String = "is here" if away <= box.TOWN_TILES else "is %d tiles away" % away
		check(txt == "%s's army %s: %d soldier%s" % [s.players[0].trade.civ_name(s, cid), where, int(h.soldiers), "" if int(h.soldiers) == 1 else "s"], "it says '%s'" % txt)
		var r: Rect2 = box.get_global_rect()
		check(root.get_visible_rect().encloses(r), "the card is on the screen %s" % r)
		check(not main.hud.toast_box.visible or not main.hud.toast_box.get_global_rect().intersects(r), "the bandits' news stands beside it")
		await _arrow_clear("army_here", false)     # no arrow once they are in the picture
		await _shot("army_here")
		await _click(box.col.get_child(0).get_node("Show"))
		await _wait(1.0)
		var at: Vector2i = box.spot(s, _host())
		var sp: Vector2 = main.tile_to_screen(at)
		check(main.command.active and root.get_visible_rect().has_point(sp), "Show: the soldiers are in the picture (%s)" % sp)
		await _shot("army_shown")
		main.command.leave(true)
		await _wait(0.3)

## map-1222 row 24: Raids tab -> Make peace -> the letter, with the real buttons (not sent: the war goes on).
func _peace() -> void:
	for z in SIZES:
		await _size(z)
		await _click(main.menu_bar.slots[main.menus.slot_of("army")])
		await _wait(0.4)
		await _click(main.army_screen.tab_buttons[ArmyScreen.T_RAIDS])
		await _wait(0.5)
		var b = main.army_screen.body.find_child("MakePeace", true, false)
		check(b != null, "a Make peace button")
		if b == null:
			return
		await _click(b)
		await _wait(0.6)
		var desk = main.civ_desk
		var ok: bool = desk != null and desk.is_open() and desk.civs.cid == cid and desk.civs.form.is_open()
		check(ok, "the letter to them is open")
		if not ok:
			return
		check(desk.civs.form.terms.size() == 1 and String(desk.civs.form.terms[0].k) == "peace" and not desk.civs.form.send_btn.disabled, "it offers peace, Send is ready: %s" % [desk.civs.form.terms])
		await _shot("peace_letter")
		desk.close()
		await _wait(0.3)

## map-1222 rows 17 + 21: the map's key list and waypoint rows; the crew bar's words.
func _map_keys() -> void:
	s.enqueue(Commands.waypoint_add(s.tick, posmod(s.colony.home.x + 42, Defs.WORLD_W), s.colony.home.y, "Iron hill", 1))
	await _wait(0.5)
	for z in SIZES:
		await _size(z)
		main.open_map()
		await _wait(0.8)
		await _shot("map_keys")
		main.close_map()
		main.command.centre_on(Vector2(s.colony.home.x, s.colony.home.y) * Defs.TILE_PX)
		await _wait(0.6)
		await _shot("crew_bar")
		main.command._set_compact(true)           # what a crowded top line gets: icon, key, one word
		await _wait(0.1)
		check(main.command._compact, "the short crew bar")
		await _shot("crew_bar_short")
		main.command.leave(true)
		await _wait(0.3)

## What the column costs a frame: the same army view, same camera, with the host on the road and with nobody.
func _perf(h: Dictionary) -> void:
	var v = main.army_view
	var vp: Vector2 = root.get_visible_rect().size / main.zoom
	var cx: float = main.camera.position.x + main.chunks.origin_x
	var cy: float = main.camera.position.y + main.chunks.origin_y
	var rows: Dictionary = s.civ_war.rows
	var best := [1e18, 1e18]
	for rep in 7:
		for k in 2:
			s.civ_war.rows = rows if k == 1 else {}
			v.update_view(cx, cy, vp, 1.0)
			var t0 := Time.get_ticks_usec()
			for i in 300:
				v.update_view(cx, cy, vp, (i % 10) / 10.0)
			best[k] = minf(best[k], (Time.get_ticks_usec() - t0) / 300.0)
	s.civ_war.rows = rows
	print("WARVIEW COST %d soldiers on the road: %.1f us a frame, nobody: %.1f us, the alarm's words and ring %d us" % [int(h.soldiers), best[1], best[0], v.cue_usec])

## The whole frame (wall time from one frame to the next, drawing included) with the host on the road and with nobody:
## same camera, the sim held still, short blocks turn and turn about so a slow spell of the machine hits both.
func _frames(h: Dictionary) -> void:
	await _size(SIZES[0])
	var rows: Dictionary = s.civ_war.rows
	var cap := Engine.max_fps
	Engine.max_fps = 0
	s.paused = true
	var ms: Array = [[], []]
	var figs := [0, 0]
	for rep in 12:
		for side in 2:
			var k := (side + rep) % 2
			s.civ_war.rows = rows if k == 1 else {}
			for i in 4:
				await process_frame
			for i in 30:
				var t0 := Time.get_ticks_usec()
				await process_frame
				ms[k].append((Time.get_ticks_usec() - t0) / 1000.0)
			figs[k] = main.army_view._fign
	s.paused = false
	s.civ_war.rows = rows
	Engine.max_fps = cap
	var out := []
	for k in 2:
		ms[k].sort()
		var sum := 0.0
		for x: float in ms[k]:
			sum += x
		out.append([ms[k][ms[k].size() / 2], sum / ms[k].size()])
	print("WARVIEW FRAME %d soldiers on the road (%d figures): median %.2f ms, mean %.2f ms; nobody (%d figures): median %.2f ms, mean %.2f ms; ratio median %.4f, mean %.4f (%d frames each)" % [
		int(h.soldiers), figs[1], out[1][0], out[1][1], figs[0], out[0][0], out[0][1], out[1][0] / out[0][0], out[1][1] / out[0][1], ms[0].size()])
