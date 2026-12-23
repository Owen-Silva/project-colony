extends "res://tools/qa/townfight_qa.gd"
## lane war-l6: a town you took, in the real game (main.tscn), with real clicks: the paper, the town's panel, its flag and
## borders on the ground, on the minimap and on the big map, Army > Raids, the rising, giving it back, and the paper of a
## capital. The soldiers are put in the town and its garrison is taken away (the storm itself is townfight_qa.gd's).
## Judge by "WARVIEW SUMMARY checks=N fail=0", no SCRIPT ERROR; then LOOK at the shots. Run: tools/cloud_heldtown_qa.sh.

const Held = preload("res://sim/civs/held_towns.gd")

func _card():
	return main.army_overlay.town

func _c(nm: String) -> Control:
	return _card().card.find_child(nm, true, false)

func _say(nm: String) -> String:
	return "<none>" if _c(nm) == null else String(_c(nm).text)

func _push(nm: String) -> void:
	var b := _c(nm)
	var up: bool = b != null and b.is_visible_in_tree() and not b.disabled
	check(up, "%s can be clicked" % nm)
	if up:
		await _click(b)
		s.apply_due()
		await _wait(0.6)

func _click_at(at: Vector2) -> void:
	main.mouse_override = at
	var mv := InputEventMouseMotion.new()
	mv.position = at
	mv.global_position = at
	root.push_input(mv, true)
	await process_frame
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
	await _wait(0.6)

## The card is on the screen, and every word in it is inside the card.
func _fits(what: String) -> void:
	var box: Rect2 = _card().card.get_global_rect()
	var k := float(root.get_visible_rect().size.y) / 360.0
	check(_card().is_open() and root.get_visible_rect().encloses(box) and box.position.y >= 45 * k and box.end.y <= 257 * k,
		"%s: the card %s is on the screen, clear of the HUD" % [what, box])
	for l in _card().card.find_children("*", "Control", true, false):
		if (l is Label or l is Button) and l.is_visible_in_tree() and not box.grow(1).encloses(l.get_global_rect()):
			check(false, "%s: %s '%s' sticks out" % [what, l.name, l.text])

func _shots(name: String, card := true) -> void:
	for z in SIZES:
		await _size(z)
		await _wait(0.7)
		if card:
			_fits(name)
		await _shot(name)

## 24 soldiers of mine stand in the town and nobody defends it any more.
func _fall(v: int) -> bool:
	sid = s.civs.civs[cid].settlements[v]
	var mid: Array = TF._plaza_mid(s.civs.layout(sid))
	_hero_to(mid[0], mid[1], 5)
	mine = TT._troops(s, 24, mid[0], mid[1])
	await _ticks(40)
	if not s.town_fight.fighting(sid):
		check(false, "a fight for town %d" % v)
		return false
	TT._defenders_gone(s, sid)
	s.town_fight.rows[sid].hold = TF.HOLD_TICKS - 60
	await _ticks(100)
	check(s.held_towns.asks.has(sid), "%s fell and the choice is mine" % s.civs.sets[sid].name)
	await _wait(1.0)
	return s.held_towns.asks.has(sid)

func _house() -> Vector2:
	var best := Vector2.ZERO
	var d := INF
	var mid := root.get_visible_rect().size * Vector2(0.6, 0.45)
	for b in s.civs.layout(sid).buildings:
		if b[0] != "house":
			continue
		var p: Vector2 = main.army_overlay.to_screen(float(b[1]) + 1.5, float(b[2]) + 1.5)
		if p.distance_to(mid) < d:
			d = p.distance_to(mid)
			best = p
	return best

func _run() -> void:
	_watch()
	await _wait(3.0)
	s = main.sim
	if main.get("landing_laws") != null and main.landing_laws.is_open():
		main.landing_laws.close()
	var sh = main.get("hud_survival")
	if sh != null and sh.has_method("close_help"):
		sh.close_help()
	for i in s.civs.civ_ids():
		if s.civs.civs[i].settlements.size() > 1 and s.civ_war._reachable(s, i, 0) and s.civs.life.alive(i) and s.civ_war._edge(s, i, 0).x >= 0:
			cid = i
			break
	if cid < 0:
		print("WARVIEW NO CIV in reach with this seed")
		quit(3)
		return
	for i in s.civs.civ_ids():
		s.players[0].trade.meet(s, i, "explored")
	TT._level(s, Defs.Difficulty.HARD)
	s.tick = Raids.PROTECTION_TICKS + 5 * DAY
	s.civs.advance_to(s.tick, s.colony)
	s.raids.set_colony(0, s.colony.home.x, s.colony.home.y, 100, 0, 0, false)
	s.raids._next_event = 1 << 50
	_dry()
	s.day_time = NOON
	var gc = main.get_node_or_null(^"GoalCards")
	if gc != null:
		gc.visible = false
	TW._rich(s, cid)
	TT._war(s, cid)
	check(s.diplo.wars != 0, "at war")
	print("WARVIEW civ %d of seed %d" % [cid, s.seed])
	if await _fall(1):
		await _village()
	if s.civs.life.alive(cid):
		await _capital()
	_end()

func _village() -> void:
	var town: String = s.civs.sets[sid].name
	check(_card().is_open() and _card().paper and _card().title.text == "You took %s" % town, "the paper comes by itself: %s" % _card().title.text)
	check(_say("LootText").contains("Once loot reaches home, you have chosen to leave.") == (int(s.held_towns.asks[sid].loot) != 0), _say("LootText"))
	await _shots("paper")
	await _push("TownLater")
	await _wait(0.6)
	check(not _card().is_open(), "decide later: it stays away")
	await _click_at(_house())
	check(_card().is_open() and _card().paper, "a click on a house of the town brings it back")
	var st: int = s.diplo.standing(cid, 0, s)
	await _push("TownKeep")
	check(s.held_towns.holder(sid) == 0 and s.diplo.standing(cid, 0, s) < st, "kept: trust %d, was %d" % [s.diplo.standing(cid, 0, s), st])
	check(_card().is_open() and not _card().paper, "now it is the town's panel")
	await _push("Tax2")
	check(int(s.held_towns.rows[sid].tax) == 2, "full tax")
	var r: Dictionary = s.held_towns.rows[sid]
	r.clock = DAY - 60
	await _ticks(90)
	await _wait(0.6)
	check(int(r.days) == 1 and _say("TownPaid").begins_with("Last tax: "), "the first day: %s" % _say("TownPaid"))
	var f: Dictionary = s.held_towns.info(s, sid)
	check(_say("TownMen").begins_with("Soldiers there: %d. Needed: %d." % [f.men, f.need]), _say("TownMen"))
	await _shots("panel")
	await _push("TownClose")
	check(not _card().is_open(), "closed")
	var mid: Array = TF._plaza_mid(s.civs.layout(sid))
	var c: Dictionary = s.civs.sets[sid]
	_hero_to(posmod(int(c.x) + int(c.r), Defs.WORLD_W), int(c.y), 0)
	await _wait(3.0)
	await _shots("border_ground", false)
	# The big map.
	_hero_to(mid[0], mid[1], 5)
	await _wait(1.0)
	await _key(KEY_M)
	check(main.map_view.visible, "M opens the map")
	main.map_view.center_on(float(c.x), float(c.y))
	await _wait(1.0)
	await _shots("map", false)
	await _click_at(main.map_view.tile_pos_to_screen(float(c.x) + 0.5, float(c.y) + 0.5))
	check(_card().is_open() and _card().sid == sid, "a click on its sign opens the panel")
	await _shots("map_panel")
	if _card().is_open():
		await _push("TownClose")
	await _key(KEY_M)
	check(not main.map_view.visible, "M closes the map")
	# Too few soldiers.
	TT._gone(s, mine.slice(1))
	mine = mine.slice(0, 1)
	for u in s.army.squads.members[mine[0]].duplicate().slice(3):   # 3 are left: too few
		s.army.kill(u)
	r.unrest = 960
	r.food = 50000000
	r.ad = maxi(int(r.ad), 60000)
	r.clock = DAY - 60
	await _ticks(90)
	check(int(r.warn) == 1 and TW._news(s, "The people of %s will rise" % town) == 1, "the warning: %s" % [r])
	for z in SIZES:
		await _size(z)
		await _click(main.menu_bar.slots[main.menus.slot_of("army")])
		await _wait(0.4)
		await _click(main.army_screen.tab_buttons[ArmyScreen.T_RAIDS])
		await _wait(0.5)
		var row = main.army_screen.body.find_child("Town_%d" % sid, true, false)
		check(row != null, "the town is in Army > Raids")
		await _shot("raids_town")
		if row != null:
			await _show_and_click(row.find_child("TownShow", true, false))
		check(not main.army_screen.is_open() and _card().is_open() and _card().sid == sid, "Show opens the panel")
		await _wait(0.4)
		_fits("warning")
		await _shot("panel_warning")
		await _push("TownClose")
	# They rise.
	r.unrest = 1000
	r.clock = DAY - 60
	_hero_to(mid[0], mid[1], 4)
	await _ticks(90)
	check(int(r.rise) != 0 and s.town_fight.fighting(sid), "they rise: %s" % [r])
	for sq in mine:
		for u in s.army.squads.members[sq]:   # (they live until the pictures are taken)
			s.army.hpmax[u] *= 50
			s.army.hp[u] = s.army.hpmax[u]
	await _ticks(150)
	await _shots("rising", false)
	await _click_at(_house())
	if not _card().is_open():   # (with squads picked the first click only drops them)
		await _click_at(_house())
	check(_card().is_open() and _say("TownNews").begins_with("The people are fighting you!"), _say("TownNews"))
	check(_say("TownMood") == "Mood: in revolt", _say("TownMood"))
	check(_c("TownBack") != null and _c("TownBack").disabled, "no giving back now")
	await _shots("rising_panel")
	if s.town_fight.rows.has(sid):
		TT._defenders_gone(s, sid)
	await _ticks(90)
	await _wait(0.6)
	check(int(r.rise) == 0 and int(r.unrest) == Held.UNREST_WON and TW._news(s, "put down the rising in %s" % town) == 1, "put down: %s" % [r])
	# Giving it back: it asks once.
	await _push("TownBack")
	check(s.held_towns.holder(sid) == 0, "the first click only asks: %s" % _say("TownBack"))
	await _shot("back_ask")
	await _push("TownBack")
	check(s.held_towns.holder(sid) == -1 and s.civs.civs[cid].settlements.has(sid), "given back")
	await _wait(1.0)
	await _shots("given_back", false)
	TT._gone(s, mine)
	mine = []
	await _ticks(TF.LEAVE_TICKS + 90)

func _capital() -> void:
	if s.diplo.wars == 0:
		TT._war(s, cid)
	if not await _fall(0):
		return
	check(_card().is_open() and _say("KeepText").contains("This is the capital"), _say("KeepText"))
	await _shots("paper_capital")
	await _push("TownKeep")
	check(not s.civs.life.alive(cid) and s.held_towns.towns_of(0).size() >= 2, "the civ has lost: %s" % [s.held_towns.towns_of(0)])
	await _shots("capital_kept")
	await _push("TownClose")
	await _key(KEY_L)
	await _shots("desk_after", false)
	await _key(KEY_L)
