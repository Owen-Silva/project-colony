extends "res://tools/qa/mp_play2.gd"
## Lane play-1224 (SCRIPT=tools/qa/mp_play1224.gd bash tools/qa/cloud_mp_play2.sh): the two-friends evening of mp_play2.gd plus
##   - each friend places a house beside the own town with the real Build picker, and sees the other's on the map;
##   - the late joiner leaves through Save & Quit, stays away AWAY_S seconds, comes back from the Recent list;
##   - the host's game keeps everybody's birth ticks of her town, so "nobody grows older" and the away card are measured.

var AWAY_S := float(OS.get_environment("AWAY")) if OS.get_environment("AWAY") != "" else 1620.0   # 5 min grace + 2 game days of rest at 1x
const GRACE := 9000

func _town(pid: int):
	return main.sim.players[pid].colony

func _people(pid: int) -> Dictionary:
	var o := {}
	for a in _town(pid).agents:
		if a.has("born"):
			o[str(int(a.id))] = int(a.born)
	return o

func _put(kind: String) -> bool:
	var me := my_pid()
	await clear_ui()
	await qa.tap(KEY_E)
	if not await until(func(): return main.inventory.is_open(), 2.0):
		return check("%s: E opens the Build picker" % kind, "open", "closed", false)
	var tile := qa.node("Tile_" + kind, main.inventory, false) as Control
	if tile == null or main.inventory.is_locked(kind):
		await clear_ui()
		return check("%s is in the Build picker" % kind, "there, not locked", "tile %s" % (tile != null), false)
	await qa.scroll_into_view(tile)
	await qa.click(tile)
	var held := await until(func(): return main.build_kind == kind and not main.inventory.is_open(), 2.0)
	if not held:
		await shot("p4_%s_not_held" % kind)
		await clear_ui()
		return check("%s: a click on its tile takes it in the hand" % kind, kind, "'%s'" % main.build_kind, false)
	var sz: Vector2i = Defs.bdef(kind).size
	var px: float = Defs.TILE_PX * float(main.zoom)
	var hero: Vector2i = main.screen_to_tile(root.get_visible_rect().size * 0.5)
	for r in range(2, 8):
		for i in 16:
			var t := hero + Vector2i(Vector2.from_angle(TAU * i / 16.0) * float(r))
			t.x = posmod(t.x, Defs.WORLD_W)
			if main.sim.placement_error_for(kind, t.x, t.y, me) != "":
				continue
			var pos: Vector2 = main.tile_to_screen(t) + Vector2(sz - Vector2i.ONE) * 0.5 * px
			if not root.get_visible_rect().grow(-40).has_point(pos) or qa.ui_at(pos) != null:
				continue
			await qa.point(pos)
			await qa.frames(3)
			if not main.ghost_ok:
				continue
			var n0: int = _town(me).buildings.size()
			await qa.click(pos)
			var ok := await until(func(): return _town(me).buildings.size() > n0, 5.0)
			check("%s: a left click places it" % kind, "one more building", "%d -> %d at %s" % [n0, _town(me).buildings.size(), t], ok)
			await qa.tap(KEY_Q)
			await shot("p4_%s_placed" % kind)
			await clear_ui()
			return ok
	await shot("p4_%s_no_spot" % kind)
	await clear_ui()
	return check("%s: a free spot near the hero" % kind, "one", "none within 7 tiles of %s" % hero, false)

func _host_letter(to_pid: int) -> void:
	await _put("house")
	await super._host_letter(to_pid)

func _late_deal() -> void:
	await _put("house")
	await super._late_deal()

func _host_pact(to_pid: int) -> void:
	await super._host_pact(to_pid)
	await _host_away(to_pid)

func _late_neighbour() -> void:
	await super._late_neighbour()
	await _late_away()

# --- one leaves for a while ---------------------------------------------------------------------------------------

func _host_away(pid: int) -> void:
	if await wait_flag("late_leaving", 900.0) == "":
		check("the friend leaves", "late_leaving", "never", false)
		return
	await until(func(): return not online_of("Lata"), 90.0)
	var t0: int = main.sim.tick
	var p0 := _people(pid)
	check("the host sees that she left", "offline", "online %s, toast '%s'" % [online_of("Lata"), main.hud.get("_toast")], not online_of("Lata"))
	await shot("p4_friend_left")
	if await open_players():
		await shot("p4_players_friend_offline")
		note("Players rows after she left: %s" % str(texts_with("Lata")).left(300))
	await clear_ui()
	note("away: tick %d, people with an age %d, all %d" % [t0, p0.size(), _town(pid).agents.size()])
	while not has_flag("late_back") and main.sim.tick - t0 < 90000:
		await qa.wait(60.0)
		note("away for %.1f game min, shield %s, her town %s" % [(main.sim.tick - t0) / 1800.0, main.sim.away(pid), _colony_line(pid)])
		if not online_of("Lata") and not has_flag("back_ages"):
			# the last look before she is back: how much older did each one get?
			_ages(pid, p0, t0)
	await wait_flag("away_done", 400.0)

func _ages(pid: int, p0: Dictionary, t0: int) -> void:
	var now: int = main.sim.tick
	var p1 := _people(pid)
	var hi: int = -1000000000
	var lo: int = 1000000000
	for id in p0:
		if p1.has(id):
			var grew: int = (now - int(p1[id])) - (now - (now - t0) - int(p0[id]))
			hi = maxi(hi, grew)
			lo = mini(lo, grew)
	var gone := p0.keys().filter(func(k): return not p1.has(k)).size()
	note("ages after %d ticks away: grew least %d most %d ticks (grace %d, day %d), gone %d, book %s" % [now - t0, lo, hi, GRACE,
		Defs.DAY_TICKS, gone, JSON.stringify(main.sim.players[pid].away)])

func _late_away() -> void:
	var code := read_flag("code")
	var me := my_pid()
	flag("late_leaving")
	if not await leave_game("the friend leaves with Save & Quit"):
		flag("late_back", "never left")
		flag("away_done")
		return
	await shot("p4_title_after_leaving")
	await qa.wait(AWAY_S)
	var r := await _recent_rejoin(code, "Lata")
	var ok := await until(func(): return main.playing, 90.0)
	check("she comes back to the same town", "playing pid %d" % me, "%s pid %d" % [r, my_pid()], ok and my_pid() == me)
	flag("late_back", r)
	if not ok:
		await shot("p4_not_back")
		flag("away_done")
		return
	var card = main.hud_survival.away_card
	var up := await until(func(): return card.visible, 60.0)
	check("the away card shows on her return", "shown", str(up), up)
	await shot("p4_away_card")
	if up:
		note("away card: '%s'" % String(card.lines.text).replace("\n", " / "))
		note("away book: %s" % JSON.stringify(main.sim.players[me].away))
		await qa.click(card.close_btn)
		var shut := await until(func(): return not card.visible, 2.0)
		check("Close shuts the away card", "gone", str(shut), shut)
	await qa.wait(2.0)
	await shot("p4_back_in_town")
	flag("away_done")
