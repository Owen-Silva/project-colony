extends "res://tools/qa/warview_qa.gd"
## join-5b: the screens that five lanes changed at the same time, in the real game (main.tscn), at both sizes:
## 1. my first world: "X's army is here" beside raid news and the goal cards, the Raids tab, the map with its key;
## 2. a town by the sea (tests/test_civ_landing.gd finds it): the Raids tab with a host that comes by sea, "Make peace",
##    and a second host by land when a civ lives on the town's own land;
## 3. a chartered sandbox town: the crew bar with the district button and its word (also 480 art px wide), the panel of a
##    held back works with "Paint a tower district", the Economy page under a long message, the map key.
## Judge by "WARVIEW SUMMARY checks=N fail=0", no SCRIPT ERROR; then LOOK at the shots. Run: tools/qa/cloud_joined.sh.

const TL = preload("res://tests/test_civ_landing.gd")
const LV = preload("res://tests/test_levels_sim.gd")
const Sim = preload("res://sim/sim.gd")
const Levels = preload("res://sim/levels.gd")
const Growth = preload("res://sim/levels_growth.gd")
const Sandbox = preload("res://sim/sandbox.gd")
const AreaStyle = preload("res://game/area_style.gd")
const DistrictLayer = preload("res://game/district_layer.gd")
const Contract = preload("res://ui/contract.gd")
const QaLib = preload("res://tools/qa/qa_lib.gd")
const Prewarm = preload("res://game/prewarm.gd")

const RAID_NEWS := "Bandits from the camp in the north-east carried off 40 goods."
const LONG_NEWS := "The outpost needs 20 stone and the town store holds 0. Build a quarry on grey rock first."
const NARROW := [Vector2i(960, 720), Vector2i(1440, 1080)]      # 480 art px wide at scale 2 and 3

var qa

func _run() -> void:
	await _wait(3.0)
	qa = QaLib.new(self, out)
	qa.main = main
	s = main.sim
	_shut()
	for k in s.civs.civ_ids():
		if s.civ_war._reachable(s, k, 0) and s.civs.life.alive(k) and s.civ_war._edge(s, k, 0).x >= 0:
			cid = k
			break
	if cid < 0:
		print("WARVIEW NO CIV in reach with this seed")
		quit(3)
		return
	await _first_world()
	await _by_sea()
	await _town()
	check(errs.count == 0, "%d errors printed" % errs.count)
	print("WARVIEW SUMMARY checks=%d fail=%d shots=%d" % [checks, fails, nshot])
	quit(0 if fails == 0 else 1)

func _shut() -> void:
	if main.title != null and main.title.visible:
		main.title.visible = false
	if main.landing_laws != null and main.landing_laws.is_open():
		main.landing_laws.close()
	main.hud_survival.close_help()

## A "Loading world..." cover is over the screen: the start one (game/prewarm.gd) or the one of a new planet's art
## (game/landing_cover.gd, up until the art is baked). Both look the same and hide the picture.
func _covered() -> bool:
	if main.chunks != null and is_instance_valid(main.chunks.cover) and not main.chunks.cover.is_queued_for_deletion():
		return true
	for n in main.get_children():
		if n.get_script() == Prewarm and is_instance_valid(n.cover):
			return true
	return false

func _uncovered() -> void:
	await _wait(1.5)
	for i in 240:
		if not _covered():
			break
		await _wait(0.5)
	check(not _covered(), "the loading cover is gone")
	await _wait(0.5)

func _shot(name: String) -> void:
	check(not _covered(), "%s: no loading cover in the picture" % name)
	await super(name)

func _apart(what: String, boxes: Dictionary) -> void:
	var names := boxes.keys()
	var hit := ""
	for i in names.size():
		var a: Control = boxes[names[i]]
		if a == null or not a.is_visible_in_tree():
			print("WARVIEW NOTE %s: no %s in the picture" % [what, names[i]])
			continue
		if not root.get_visible_rect().encloses(a.get_global_rect()):
			hit += " %s off the screen %s" % [names[i], a.get_global_rect()]
		for j in range(i + 1, names.size()):
			var b: Control = boxes[names[j]]
			if b != null and b.is_visible_in_tree() and a.get_global_rect().intersects(b.get_global_rect()):
				hit += " %s %s on %s %s" % [names[i], a.get_global_rect(), names[j], b.get_global_rect()]
	check(hit == "", "%s: nothing covers another%s" % [what, hit])

func _first_world() -> void:
	s.players[0].trade.meet(s, cid, "explored")
	for i in Defs.RES_COUNT:
		s.colony.stock[i] = maxi(4, s.colony.capacity() * 5 / 10 / Defs.RES_COUNT)
	s.difficulty = Defs.Difficulty.HARD
	s.tick = Raids.PROTECTION_TICKS + 5 * DAY
	s.civs.advance_to(s.tick, s.colony)
	s.raids.set_colony(0, s.colony.home.x, s.colony.home.y, 100, 0, 0, false)
	s.raids._next_event = 1 << 50
	_dry()
	TW._rich(s, cid)
	s.civs.life.civ[cid].ad = 2500000
	s.civs.life.civ[cid].tech = 2
	TW._anger(s, cid)
	check(TW._go(self, s, s.tick + 25 * DAY, cid, St.HERE), "they arrive")
	if TW._state(s, cid) != St.HERE:
		return
	s.day_time = NOON
	var h := _host()
	_hero_to(int(h.edge[0]), int(h.edge[1]), 3)
	await _wait(8.0)
	s.paused = true
	_hero_to(s.colony.home.x, s.colony.home.y, 1)
	for z in SIZES:
		await _size(z)
		main.command.leave(true)
		main.hud.toast(RAID_NEWS)
		await _wait(1.2)
		var gc = main.get_node_or_null(^"GoalCards")
		check(main.hud.army_banner.visible, "the army's card is up")
		check(gc != null and gc.col.is_visible_in_tree(), "the goal cards are up")
		_apart("army here", {"army card": main.hud.army_banner, "news": main.hud.toast_box, "goals": gc.col if gc != null else null})
		await _shot("army_news_goals")
	await _raids_tab("land_host", "Attacking now")
	s.paused = false

func _by_sea() -> void:
	var w: Array = TL._angry(self, St.MUSTER)
	if w[0] == null:
		return
	s = w[0]
	cid = w[1]
	var g = s.world.gen
	var home: Vector2i = s.colony.home
	var near := -1
	for k in s.civs.civ_ids():
		if k != cid and s.civs.life.alive(k) and s.civ_war._reachable(s, k, 0) and s.civ_war._edge(s, k, 0).x >= 0 \
				and g.land_label(posmod(s.civs.life.civ[k].x, Defs.WORLD_W), s.civs.life.civ[k].y) == g.land_label(home.x, home.y):
			near = k
			break
	if near >= 0:
		TW._rich(s, near)
		TW._anger(s, near)
		check(TW._go(self, s, s.tick + 16 * DAY, near, St.MUSTER), "a second host, by land")
	else:
		print("WARVIEW NOTE no civ on the town's own land: the land host is in the first world's picture only")
	print("WARVIEW hosts now: %s" % [s.civ_war.rows.keys()])
	main._attach(s)
	_shut()
	s.paused = true
	await _uncovered()
	for z in SIZES:
		await _size(z)
		await _click(main.menu_bar.slots[main.menus.slot_of("army")])
		await _wait(0.4)
		await _click(main.army_screen.tab_buttons[ArmyScreen.T_RAIDS])
		await _wait(0.5)
		for k in ([cid, near] if near >= 0 else [cid]):
			var row = main.army_screen.body.find_child("Host_%d" % k, true, false)
			var txt := ""
			if row != null:
				for l in row.find_children("*", "Label", true, false):
					txt += l.text + " | "
				check(row.find_child("MakePeace", true, false) != null, "host %d has its Make peace button" % k)
			check(row != null and txt.contains("by sea") == (k == cid), "host %d (%s): %s" % [k, "sea" if k == cid else "land", txt])
		await _shot("raids_sea")
		await _click(main.menu_bar.slots[main.menus.slot_of("army")])
		await _wait(0.2)

func _town() -> void:
	s = Sim.new()
	s.new_game(7171)
	Sandbox.setup_new(s, Sandbox.START_TOWN, true)
	var c = s.colony
	c.tech.done["skyscrapers"] = true
	c.tech.done["arcologies"] = true
	main._attach(s)
	_shut()
	_dry()
	s.day_time = NOON
	await _uncovered()
	check(DistrictLayer.open_for(c), "a chartered town with level 6 researched")
	for z in SIZES + NARROW:
		await _size(z)
		await qa.cmd_set(true)
		await _wait(1.0)
		var b: Button = main.command.buttons.get(AreaStyle.DISTRICT)
		var word: Label = b.get_node("Word")
		check(b.is_visible_in_tree(), "the district button is on the crew bar")
		check(root.get_visible_rect().encloses(main.command.card.get_global_rect()), "the crew bar is on the screen %s" % main.command.card.get_global_rect())
		check(word.is_visible_in_tree() == main.command._compact, "short bar %s: its word '%s', button '%s'" % [main.command._compact, word.text, b.text])
		await _shot("crew_bar_%d" % z.x)
		main.command._set_compact(true)
		await process_frame
		check(word.is_visible_in_tree() and word.text != "", "the short bar's word '%s'" % word.text)
		await _shot("crew_short_%d" % z.x)
		main.command.leave(true)
		await _wait(0.3)
	s.paused = true
	var b2 := _works(c)
	check(not b2.is_empty(), "a held back works at level 6: %s" % b2.get("kind", "none"))
	if not b2.is_empty():
		if int(b2.get("own", 0)) == 0:
			b2["eo"] = 1
		for z in SIZES:
			await _size(z)
			main.select_building(int(b2.id))
			await _wait(0.6)
			var lp = main.hud_colony.levels
			var badge = qa.node("LevelBadge")
			if badge != null and not lp.paint_btn.is_visible_in_tree():
				await qa.scroll_into_view(badge)
				await qa.click(badge)
				await _wait(0.4)
			check(lp.paint_btn.is_visible_in_tree(), "the paint button is in the panel")
			await qa.scroll_into_view(lp.paint_btn)
			await _wait(0.3)
			check(root.get_visible_rect().encloses(lp.paint_btn.get_global_rect()), "whole on the screen %s" % lp.paint_btn.get_global_rect())
			await _shot("owner_panel")
			main.deselect()
			await _wait(0.2)
	for z in SIZES:
		await _size(z)
		main.econ_screen.open(s)
		main.econ_screen.show_page("officials")
		main.hud.toast(LONG_NEWS)
		await _wait(0.8)
		_apart("Economy", {"tabs": main.econ_screen.tabs, "message": main.hud.toast_box})
		await _shot("economy_long")
		main.econ_screen.close()
		main.hud.drop_toast(LONG_NEWS)
		main.open_map()
		await _wait(1.0)
		await _shot("map_key")
		main.close_map()
		await _wait(0.3)

## A works raised to level 6 by the sim's own rules that only the missing district holds back (as tools/qa/districtqa.gd).
func _works(c) -> Dictionary:
	c.tech.sandbox = true
	var all: Array = c.buildings.filter(func(x) -> bool: return not Contract.is_storage(s, int(x.id)))
	for b in all:
		if Growth._homes_like(String(b.kind)) or not Levels.valid_level(String(b.kind), 7) or not b.done:
			continue
		var own := int(b.get("own", 0))
		b["own"] = 0
		while Levels.lv(b) < 6:
			LV._fill(c, b, Levels.lv(b) + 1)
			if Levels.apply_upgrade(c, Commands.upgrade(s.tick, int(b.id), Levels.lv(b) + 1)) != "":
				break
			if b.has("up"):
				Levels.finish_upgrade(c, b)
		b["own"] = own
		if Levels.lv(b) == 6 and String(Growth.desirability(c, b).block) == "no_district":
			return b
	return {}
