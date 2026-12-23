extends "res://tools/qa/mp_real.gd"
const Defs = preload("res://sim/defs.gd")
const Commands = preload("res://sim/commands.gd")
## Lane hot-unlock: two real games on one world (tools/qa/cloud_mp_unlock.sh). My own research unlocks MY buildings:
##   1. Lata (the SECOND player) clicks Mining + Smelting on the real tech screen; the host sends her the research
##      points (a "cheat" with her pid, so the run takes minutes, not an hour). Her Smelter opens in the picker and in
##      Build mode, she picks it and places it with real clicks; the host's Smelter stays locked.
##   2. The host researches Roads: his Road opens, hers stays locked.
## Prints the same MPQA CHECK / NOTE / SHOT lines as mp_real.gd.

const SMALL := Vector2i(1280, 720)
const BIG := Vector2i(1920, 1080)

func _run() -> void:
	note("start unlock role=%s profile=%d version=%s" % [role, Session.profile(), Session.game_version()])
	await until(func(): return main.title != null and main.title.visible, 30.0)
	await qa.wait(1.0)
	match role:
		"host": await _u_host()
		"late": await _u_late()
	_finish()

func _col(pid: int):
	return main.sim.players[pid].colony if main.sim != null and pid >= 0 and pid < main.sim.players.size() else null

func _count(pid: int, kind: String) -> int:
	var n := 0
	for b in _col(pid).buildings:
		if b.kind == kind:
			n += 1
	return n

## Real clicks on the tech screen: the first card plain (starts it), the others with Shift (queued).
func _u_research(ids: Array, name: String) -> bool:
	var ts = main.tech_screen
	await clear_ui()
	await qa.tap(KEY_R)
	if not await until(func(): return ts.is_open(), 5.0):
		return check("%s: R opens the tech screen" % name, "open", "closed", false)
	var tech = _col(my_pid()).tech
	for i in ids.size():
		var id: String = ids[i]
		var card := qa.node("Card_" + id, ts) as Control
		if card == null:
			check("%s: tech card %s" % [name, id], "on the tech screen", "none", false)
			continue
		var sc = ts.get("tree_scroll")
		if sc is ScrollContainer:
			sc.ensure_control_visible(card)
			await qa.frames(3)
		if i > 0:
			qa.key(KEY_SHIFT, true)
			await qa.frames(1)
		await qa.click(card, MOUSE_BUTTON_LEFT, i > 0)
		if i > 0:
			qa.key(KEY_SHIFT, false)
			await qa.frames(1)
		var ok := await until(func(): return tech.current == id or tech.queue.has(id), 8.0)
		check("%s: a click on the %s card starts or queues it" % [name, id], "current or queued",
			"current '%s' queue %s" % [tech.current, str(tech.queue)], ok)
	await shot("tech_%s" % name)
	await clear_ui()
	return true

## The lock of each kind in the E picker and the Build mode dock, read off the real menus. want: kind -> locked.
func _u_menus(item: String, want: Dictionary, shot_name: String) -> void:
	await clear_ui()
	await qa.tap(KEY_E)
	var up := await until(func(): return main.inventory.is_open(), 5.0)
	check("%s: E opens the picker" % item, "open", str(up), up)
	for kind in want:
		var tile := qa.node("Tile_" + kind, main.inventory, false) as Control
		var got: bool = main.inventory.is_locked(kind)
		check("%s: picker %s" % [item, kind], "locked %s" % want[kind],
			"locked %s, tile %s, tip '%s'" % [got, tile != null, tile.tooltip_text if tile != null else ""],
			tile != null and got == bool(want[kind]))
	var first := qa.node("Tile_" + String(want.keys()[0]), main.inventory, false) as Control
	if first != null:
		await qa.scroll_into_view(first)
		await qa.point(qa.center_of(first))
		await qa.wait(0.8)
	await shot(shot_name + "_picker")
	await qa.set_window(BIG)
	await qa.wait(0.6)
	if first != null:
		await qa.point(qa.center_of(first))
		await qa.wait(0.8)
	await shot(shot_name + "_picker_1920")
	await qa.set_window(SMALL)
	await qa.wait(0.4)
	await clear_ui()
	if main.build_mode.dock != null and main.build_mode.dock.is_visible_in_tree():
		await qa.tap(KEY_1)     # Esc leaves Build mode up (no layer): 1 closes it first, or the next 1 would
		await qa.wait(0.4)
	await qa.tap(KEY_1)
	var dock = main.build_mode.dock
	up = await until(func(): return main.build_mode.dock != null and main.build_mode.dock.is_visible_in_tree(), 5.0)
	dock = main.build_mode.dock
	check("%s: 1 opens Build mode" % item, "dock shown", str(up), up)
	if up:
		await qa.wait(1.0)      # REFRESH_S
		for kind in want:
			var got2: bool = dock.is_locked(kind)
			check("%s: Build mode %s" % [item, kind], "locked %s" % want[kind], "locked %s" % got2, got2 == bool(want[kind]))
		dock.show_row(String(want.keys()[0]))      # for the shots: the row in view
		await qa.frames(3)
		await shot(shot_name + "_dock")
		await qa.set_window(BIG)
		await qa.wait(0.6)
		dock.show_row(String(want.keys()[0]))
		await qa.frames(3)
		await shot(shot_name + "_dock_1920")
		await qa.set_window(SMALL)
		await qa.wait(0.4)
	await clear_ui()

## Picks the kind in the E picker and puts it on a free spot near the hero, all by mouse.
func _u_place(kind: String) -> bool:
	await clear_ui()
	await qa.tap(KEY_E)
	await until(func(): return main.inventory.is_open(), 5.0)
	var tile := qa.node("Tile_" + kind, main.inventory, false) as Control
	if tile == null:
		return check("Lata picks the %s" % kind, "tile", "none", false)
	await qa.scroll_into_view(tile)
	await qa.click(tile)
	var held := await until(func(): return main.build_kind == kind and not main.inventory.is_open(), 5.0)
	check("Lata: a click on the %s tile puts it in her hand" % kind, "hand %s, picker closed" % kind,
		"hand '%s', picker open %s" % [main.build_kind, main.inventory.is_open()], held)
	if not held:
		await shot("pick_failed")
		return false
	var sz: Vector2i = Defs.bdef(kind).size
	var px: float = Defs.TILE_PX * float(main.zoom)
	var hero: Vector2i = main.my_hero_tile()
	var tried := 0
	for r in range(2, 8):
		for dy in range(-r, r + 1):
			for dx in range(-r, r + 1):
				if maxi(absi(dx), absi(dy)) != r or tried >= 12:
					continue
				var t := hero + Vector2i(dx, dy)
				if main.my_placement_error(kind, t.x, t.y) != "":
					continue
				var pos: Vector2 = main.tile_to_screen(t) + Vector2(sz - Vector2i.ONE) * 0.5 * px
				if not root.get_visible_rect().grow(-30.0).has_point(pos) or qa.ui_at(pos) != null:
					continue
				tried += 1
				await qa.point(pos)
				await qa.frames(3)
				if main.my_placement_error(kind, main.ghost_tile.x, main.ghost_tile.y) != "":
					continue
				await shot("ghost")
				var n0 := _count(my_pid(), kind)
				await qa.click(pos)
				if await until(func(): return _count(my_pid(), kind) > n0, 8.0):
					note("placed %s at %s" % [kind, main.ghost_tile])
					await qa.tap(KEY_Q)
					return true
	note("no spot took the %s: hero %s, tried %d" % [kind, hero, tried])
	await shot("place_failed")
	return false

func _u_host() -> void:
	var code := await _host_start()
	if code == "":
		return
	flag("code", code)
	flag("late_go")
	var lp := (await wait_flag("late_in", 600.0)).to_int()
	check("Lata is in the world as another player", "pid > 0", str(lp), lp > 0)
	if lp <= 0:
		flag("end", "late never arrived")
		return
	await wait_flag("late_queued", 600.0)
	net().ls.host_sys(Commands.cheat(int(main.sim.tick), "research", [60], lp))
	var ok := await until(func(): return _col(lp).tech.unlocked("smelting"), 20.0)
	check("Lata's smelting is done on the host's machine", "done", str(ok), ok)
	check("the host's own smelting is not done", "not done", str(_col(0).tech.unlocked("smelting")), not _col(0).tech.unlocked("smelting"))
	await _u_menus("host after LATA's research", {"smelter": true, "road": true}, "a_host")
	await wait_flag("late_placed", 900.0)
	check("Lata's smelter site is on the host's machine too", "1 in her colony, 0 in his",
		"%d / %d" % [_count(lp, "smelter"), _count(0, "smelter")], _count(lp, "smelter") == 1 and _count(0, "smelter") == 0)
	# the other way round
	await _u_research(["mining", "roads"], "host")
	net().ls.host_sys(Commands.cheat(int(main.sim.tick), "research", [60], 0))
	ok = await until(func(): return _col(0).tech.unlocked("roads"), 20.0)
	check("the host's roads are done", "done", str(ok), ok)
	flag("host_roads")
	await _u_menus("host after HIS research", {"road": false, "smelter": true}, "b_host")
	await wait_flag("late_done", 900.0)
	flag("end", "done")

func _u_late() -> void:
	var code := await wait_code(600.0)
	if code == "":
		return
	var r := await ui_join(code, 60.0)
	if r == "names":
		r = await names_continue("Lata")
	var ok := await until(func(): return main.playing, 90.0)
	check("Lata joins with the code", "playing", r, ok)
	if not ok:
		await shot("not_playing")
		return
	await qa.wait(3.0)
	var me := my_pid()
	flag("late_in", str(me))
	await _u_menus("Lata before any research", {"smelter": true, "road": true}, "a_late")
	await _u_research(["mining", "smelting"], "late")
	flag("late_queued")
	ok = await until(func(): return _col(me).tech.unlocked("smelting"), 40.0)
	check("Lata's smelting is done", "done", str(ok), ok)
	await qa.wait(1.0)
	await shot("research_done")
	await _u_menus("Lata after HER research", {"smelter": false, "road": true}, "b_late")
	ok = await _u_place("smelter")
	check("Lata places her smelter", "a site in her colony", str(ok), ok)
	await qa.wait(1.0)
	await shot("placed")
	flag("late_placed")
	await wait_flag("host_roads", 900.0)
	await until(func(): return _col(0).tech.unlocked("roads"), 20.0)
	await _u_menus("Lata after the HOST's research", {"road": true, "smelter": false}, "c_late")
	flag("late_done")
