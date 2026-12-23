extends "res://tools/qa/civdesk_qa.gd"
## Lane war-l7: a civ comes by sea, as the player sees it: the demand paper, the Raids tab, the craft on the far crossing,
## the real craft off the beach, the soldiers ashore, the way back to the craft. The world is tests/test_civ_landing.gd's
## (a town on another landmass); the sim is held still for every picture and the hero stands where the picture is.
## Run by tools/cloud_civdesk_qa.sh with CIVDESK_SCRIPT=warsea_qa. Judge by LETTERSQA SUMMARY, then LOOK at shots/civs_sea_*.png.

const TW = preload("res://tests/test_civ_war.gd")
const SEA = preload("res://tests/test_civ_landing.gd")
const CivWar = preload("res://sim/civs/civ_war.gd")
const AD = preload("res://sim/army/army_defs.gd")
const ArmyScreen = preload("res://ui/army_screen.gd")
const St = CivWar.St
const Ph = CivWar.Landing.Ph

var cid := -1

## The "Loading world..." cover is over the screen (landing_cover.gd or prewarm.gd).
func _covered() -> bool:
	for n in root.find_children("*", "", true, false):
		var sc = n.get_script()
		if sc == null:
			continue
		if sc.resource_path.ends_with("landing_cover.gd") and n.visible:
			return true
		if sc.resource_path.ends_with("prewarm.gd") and n.cover != null and is_instance_valid(n.cover):
			return true
	return false

## No picture and no press before the loading cover is gone: one of the cover shows nothing.
func _uncover(name: String) -> void:
	var t0 := Time.get_ticks_msec()
	while _covered() and Time.get_ticks_msec() - t0 < 120000:
		await _frames(5)
	ok("uncovered_" + name, not _covered(), "the loading cover is still up after two minutes")

func shot(name: String) -> String:
	await _uncover(name)
	return await super.shot(name)

func check(cond: bool, why := "") -> void:
	if not cond:
		ok("world", false, why)

## The hero ASIDE tiles west of tile p, whatever is there (the sim is held still): the ground round p is seen live and
## the hero does not stand on the thing in the picture.
const ASIDE := 5
func _at(p: Vector2i) -> void:
	s.hero_x = posmod(p.x - ASIDE, Defs.WORLD_W) * Defs.SUB + Defs.SUB / 2
	s.hero_y = clampi(p.y, 3, Defs.WORLD_H - 3) * Defs.SUB + Defs.SUB / 2
	s.prev_x = s.hero_x
	s.prev_y = s.hero_y
	s.hero_hp = Defs.HERO_HP
	s.day_time = DAY * 3 / 10
	s.storm_t = 0
	s.players[int(main.me)].explore.reveal_now(s)
	await create_timer(4.0).timeout

func _units() -> Array:
	var at := Vector2.ZERO
	var x0 := 0
	var n := 0
	for u in s.civ_war._units(s, s.civ_war.rows[cid]):
		if n == 0:
			x0 = s.army.x[u] / AD.SUB
		at += Vector2(Defs.wrap_dx(s.army.x[u] / AD.SUB, x0), s.army.y[u] / AD.SUB)
		n += 1
	return [Vector2i(posmod(x0 + roundi(at.x / maxi(n, 1)), Defs.WORLD_W), roundi(at.y / maxi(n, 1))), n]

func _raids_tab(name: String, words: String) -> void:
	await hit("army_" + name, main.menu_bar.slots[main.menus.slot_of("army")])
	await _frames(6)
	await hit("raids_" + name, main.army_screen.tab_buttons[ArmyScreen.T_RAIDS])
	await _frames(12)
	var row = main.army_screen.body.find_child("Host_%d" % cid, true, false)
	var t := ""
	if row != null:
		for l in row.find_children("*", "Label", true, false):
			t += l.text + " | "
	ok("raids_" + name, t.contains(words), "'%s' in: %s" % [words, t])
	info("raids %s: %s" % [name, t])
	await shot("sea_raids_" + name)
	await hit("army_shut_" + name, main.menu_bar.slots[main.menus.slot_of("army")])
	await _frames(6)

func _run() -> void:
	await _frames(30)
	var w := SEA._angry(self, St.MUSTER)
	s = w[0]
	if s == null:
		_sum()
		return
	cid = w[1]
	s.players[0].name = "Owen"
	main._attach(s)
	if main.title != null and main.title.visible:
		main.title.visible = false
	if main.landing_laws != null and main.landing_laws.is_open():
		main.landing_laws.close()
	var gc = main.get_node_or_null(^"GoalCards")
	if gc != null:
		gc.visible = false
	main.mouse_override = Vector2(4, 4)
	main.playing = true
	s.paused = true
	lui = NoHud.new()
	await settle()
	await _uncover("start")
	var q: Dictionary = s.civ_war.sea.rows[cid]
	info("trip %s" % [s.civ_war.host_info(cid)])
	for x in s.players[0].trade.news:
		if str(x).contains("sea"):
			info("news: %s" % [x])
	# 1. the warning
	await key(KEY_L)
	if not ok("l_opens", main.civ_desk != null and main.civ_desk.is_open(), "L did not open the desk"):
		_sum()
		return
	desk = main.civ_desk
	await hit("row", desk.civs.rows.get(cid))
	ok("war_text", txt("WarText").contains("They come by sea and mean to land about"), txt("WarText"))
	info("paper: %s" % txt("WarText"))
	await desk_fits("sea_demand")
	await shot("sea_demand")
	await key(KEY_L)
	await _raids_tab("arming", "Arming, comes by sea")
	# 2. on the water, far away
	ok("marches", TW._go(self, s, s.tick + 6 * DAY, cid, St.MARCH), "state %d" % TW._state(s, cid))
	var h: Dictionary = s.civ_war.host_info(cid)
	await _raids_tab("coming", "Coming by sea")
	for f: Array in [["coast", 0.12], ["crossing", 0.5]]:
		s.tick = int(h.launch) + int(q.walk) + int(int(q.sail) * f[1])
		await _at(Vector2i(int(q.cx) + roundi(Defs.wrap_dx(int(q.sx), int(q.cx)) * f[1]), int(q.cy) + roundi((int(q.sy) - int(q.cy)) * f[1])))
		var figs := 0
		for i in main.army_view._mvis.size():
			figs += int(main.army_view._mvis[i])
		info("%s: %d craft drawn" % [f[0], figs])
		await shot("sea_" + f[0])
	# 3. the real craft off the beach
	ok("here", TW._go(self, s, s.tick + 6 * DAY, cid, St.HERE), "state %d" % TW._state(s, cid))
	for i in 200:
		s.step()
	var at := _units()
	ok("riding", SEA._ph(s, cid) == Ph.IN and at[1] > 0 and not SEA._boats(s, cid).is_empty(), "phase %d, %s, craft %s" % [SEA._ph(s, cid), at, SEA._boats(s, cid)])
	await _at(at[0])
	await shot("sea_offshore")
	await _raids_tab("offshore", "Landing craft off your coast")
	# 4. ashore
	ok("ashore", SEA._to(self, s, cid, Ph.ASHORE), "phase %d" % SEA._ph(s, cid))
	at = _units()
	ok("soldiers", at[1] > 0, "%s" % [at])
	await _at(at[0])
	await shot("sea_landing")
	for i in 400:
		s.step()
	at = _units()
	await _at(at[0])
	await shot("sea_march")
	# 5. back to the craft and away
	ok("board", SEA._to(self, s, cid, Ph.BOARD, 40000), "phase %d" % SEA._ph(s, cid))
	for i in 300:
		s.step()
	await _at(Vector2i(int(q.bx), int(q.by)))
	await shot("sea_boarding")
	ok("out", SEA._to(self, s, cid, Ph.OUT, 20000), "phase %d" % SEA._ph(s, cid))
	for i in 120:
		s.step()
	await _at(_units()[0])
	await shot("sea_leaving")
	_sum()
