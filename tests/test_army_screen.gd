extends RefCounted
## Lane army-ui-screen: ui/army_screen.gd (the Army screen, bar slot 8). Scene tests (tree up): a real Sim, the
## screen under t.root, its buttons pressed through their `pressed` signals; every check reads what the screen
## emits (command / place / select_squads) or the rows it built. The sim is only changed by the test itself.

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const Colony = preload("res://sim/colony.gd")
const Commands = preload("res://sim/commands.gd")
const CommandsArmy = preload("res://sim/army/commands_army.gd")
const AD = preload("res://sim/army/army_defs.gd")
const B = preload("res://sim/army/barracks.gd")
const CA = preload("res://sim/colony_army.gd")
const ArmyScreen = preload("res://ui/army_screen.gd")

const SEED := 6161

static func _apply_now(s, cmds: Array) -> void:
	for c in cmds:
		c["tick"] = s.tick
		s.enqueue(c)
	s.apply_due()

static func _spot(c, kind: String) -> Vector2i:
	var sz: Vector2i = Defs.bdef(kind).size
	for off: Vector2i in Colony._rings(20):
		var x: int = c.home.x + off.x
		var y: int = c.home.y + off.y
		if c.placement_error(kind, x, y) != "":
			continue
		var ok := true
		for oy in range(-1, sz.y + 1):
			for ox in range(-1, sz.x + 1):
				if not c.world.passable(x + ox, y + oy):
					ok = false
		if ok:
			return Vector2i(posmod(x, Defs.WORLD_W), y)
	return Vector2i(-1, -1)

## [sim, barracks id]; id 0 when no spot was found.
static func _with_barracks(seed: int) -> Array:
	var s = Sim.new()
	s.new_game(seed)
	s.step()
	var c = s.colony
	for i in Defs.RES_COUNT:
		c.stock[i] = 5000
	c.add_colonists(10)   # 5 starters leave room for 1 recruit above the work floor; the tests recruit 2-3
	var p := _spot(c, B.KIND)
	if p.x == -1:
		return [s, 0]
	var id: int = c.place(B.KIND, p.x, p.y)
	if id <= 0:
		return [s, 0]
	c.complete(c.building(id))
	return [s, id]

## [sim, barracks id, my squad ids] after recruiting 3 militia through the command path and a few ticks.
static func _with_squad(seed: int) -> Array:
	var r := _with_barracks(seed)
	var s = r[0]
	if int(r[1]) <= 0:
		return [s, 0, []]
	_apply_now(s, [Commands.recruit(0, int(r[1]), "militia", 3)])
	for i in 5:
		s.step()
	var sqs: Array = []
	for q in s.army.squads.n:
		if s.army.squads.is_live(q) and int(s.army.squads.faction[q]) == AD.player_faction(0):
			sqs.append(q)
	return [s, int(r[1]), sqs]

func _screen(t, s):
	var scr = ArmyScreen.new()
	t.root.add_child(scr)
	scr.open(s)
	return scr

static func _find(scr, name: String):
	return scr.root.find_child(name, true, false)

func scene_test_army_screen_no_barracks_place(t) -> void:
	var s = Sim.new()
	s.new_game(SEED)
	s.step()
	var scr = _screen(t, s)
	t.check(scr.is_open() and scr.menu_unlocked(), "opens; always unlocked")
	var hit := false
	for l in scr.body.get_children():
		if l is Label and String(l.text) == "Build a Barracks":
			hit = true
	t.check(hit, "no barracks: the Recruit tab says Build a Barracks")
	t.check(_find(scr, "Recruit") == null, "no barracks: no Recruit button")
	var got := []
	scr.place.connect(func(k): got.append(k))
	var pb = _find(scr, "PlaceBarracks")
	t.check(pb != null, "no barracks: a Place Barracks button")
	if pb != null:
		pb.pressed.emit()
	t.check(got == ["barracks"], "Place emits place(\"barracks\") (%s)" % [got])
	t.check(not scr.is_open(), "placing closes the screen")
	scr.queue_free()

func scene_test_army_screen_recruit_command(t) -> void:
	var r := _with_barracks(SEED)
	var s = r[0]
	var bid: int = r[1]
	t.check(bid > 0, "a finished barracks was placed")
	var scr = _screen(t, s)
	var got := []
	scr.command.connect(func(c): got.append(c))
	t.check(_find(scr, "PlaceBarracks") == null, "with a barracks: no Place button on Recruit")
	var plus = _find(scr, "Plus")
	if plus != null:
		plus.pressed.emit()
	var archer = _find(scr, "Cls_archer")
	if archer != null:
		archer.pressed.emit()
	var go = _find(scr, "Recruit")
	t.check(go != null and not go.disabled, "Recruit button enabled")
	if go != null:
		go.pressed.emit()
	var want := Commands.recruit(s.tick, bid, "archer", 2)
	t.check(got.size() == 1 and str(got[0]) == str(want), "Recruit emits %s (got %s)" % [want, got])
	t.check(s.colony.mil == null, "the screen did not touch the sim")
	scr.queue_free()

## simp-a 12: Recruit shows what the colony can field now plus the next era greyed (with what to research), never
## the far eras; a kit already in the armoury opens its class; the cost line says how many colonists leave work.
func test_army_recruit_cls_state(t) -> void:
	var AScr = load("res://ui/army_screen.gd")
	var B = load("res://sim/army/barracks.gd")
	var mil: int = B.cls_index("militia")
	var rif: int = B.cls_index("rifleman")
	var mg: int = B.cls_index("machine_gunner")
	t.check(AScr.cls_state(mil, 0, false) == AScr.CLS_OPEN, "era 0: militia open")
	t.check(AScr.cls_state(rif, 0, false) == AScr.CLS_GREY, "era 0: rifleman (next era) greyed")
	t.check(AScr.cls_state(mg, 0, false) == AScr.CLS_HIDDEN, "era 0: machine gunner (two eras on) hidden")
	t.check(AScr.cls_state(rif, 0, true) == AScr.CLS_OPEN, "rifles in the armoury: rifleman open")
	t.check(AScr.cls_state(mg, 1, false) == AScr.CLS_GREY and AScr.cls_state(rif, 1, false) == AScr.CLS_OPEN,
		"era 1: rifleman open, machine gunner greyed")
	t.check(AScr.era_lock(1) == "Research Firearms first", "era 1 lock: %s" % AScr.era_lock(1))
	t.check(AScr.era_lock(2).begins_with("Research ") and " or " in AScr.era_lock(2), "era 2 lock: %s" % AScr.era_lock(2))

func scene_test_army_screen_recruit_list_and_cost(t) -> void:
	var r := _with_barracks(SEED)
	var s = r[0]
	var scr = _screen(t, s)
	t.check(_find(scr, "Cls_militia") != null and not _find(scr, "Cls_militia").disabled, "militia listed and open")
	var rif = _find(scr, "Cls_rifleman")
	t.check(rif != null and rif.disabled and rif.tooltip_text == "Research Firearms first",
		"rifleman greyed with what to research: %s" % (rif.tooltip_text if rif != null else "none"))
	t.check(_find(scr, "Cls_machine_gunner") == null and _find(scr, "Cls_light_tank") == null,
		"modern units and tanks are not listed on day one")
	var tk = _find(scr, "TakesText")
	t.check(tk != null and tk.text == "Recruiting takes 1 colonist off their jobs.", "cost line: %s" % (tk.text if tk != null else "none"))
	_find(scr, "Plus").pressed.emit()
	tk = _find(scr, "TakesText")
	t.check(tk != null and tk.text == "Recruiting takes 2 colonists off their jobs.", "cost line follows the count: %s" % (tk.text if tk != null else "none"))
	scr.queue_free()

func scene_test_army_screen_roster_and_orders(t) -> void:
	var r := _with_squad(SEED)
	var s = r[0]
	var sqs: Array = r[2]
	t.check(sqs.size() >= 1, "recruiting formed a squad (%d)" % sqs.size())
	if sqs.is_empty():
		return
	var q: int = sqs[0]
	var scr = _screen(t, s)
	scr.show_tab(ArmyScreen.T_SQUADS)
	t.check(scr.tab_buttons[ArmyScreen.T_SQUADS].button_pressed and not scr.tab_buttons[ArmyScreen.T_RECRUIT].button_pressed,
		"show_tab lights only the shown tab")
	t.check(_find(scr, "Squad_%d" % q) != null, "a header row for squad %d" % q)
	var ids: Array = []
	for u in (s.army.squads.members[q] as PackedInt32Array):
		ids.append(u)
	var rows := 0
	for u in ids:
		var l = _find(scr, "Soldier_%d" % u)
		if l != null and String(l.text).find("Militia") >= 0 and String(l.text).find("hp") >= 0:
			rows += 1
	t.check(rows == ids.size() and rows > 0, "one roster row per soldier with class and hp (%d/%d)" % [rows, ids.size()])
	var got := []
	scr.command.connect(func(c): got.append(c))
	var f = _find(scr, "Form_%d_2" % q)
	if f != null:
		f.pressed.emit()
	var st = _find(scr, "Stance_%d_0" % q)
	if st != null:
		st.pressed.emit()
	t.check(got.size() == 2 and str(got[0]) == str(CommandsArmy.squad_set(s.tick, q, "formation", 2))
		and str(got[1]) == str(CommandsArmy.squad_set(s.tick, q, "stance", 0)), "squad_set formation + stance (%s)" % [got])
	got.clear()
	var d = _find(scr, "Discharge_%d" % q)
	t.check(d != null, "a Discharge button")
	if d != null:
		d.pressed.emit()
	t.check(got.is_empty() and _find(scr, "Confirm_%d" % q) != null, "Discharge asks first (no command yet)")
	var y = _find(scr, "Confirm_%d" % q)
	if y != null:
		y.pressed.emit()
	t.check(got.size() == 1 and str(got[0]) == str(Commands.discharge(s.tick, ids, q)),
		"confirm emits discharge of the squad (%s)" % [got])
	var sel := []
	scr.select_squads.connect(func(a): sel.append(a))
	scr.set_selected([q])
	t.check(String(_find(scr, "Squad_%d" % q).text).begins_with(">"), "set_selected marks the squad")
	var sb = _find(scr, "Select_%d" % q)
	if sb != null:
		sb.pressed.emit()
	t.check(sel.size() == 1 and sel[0] == [q], "Select emits select_squads([%d]) (%s)" % [q, sel])
	t.check(not scr.is_open(), "selecting closes the screen")
	scr.queue_free()

func scene_test_army_screen_supply_raids_defences(t) -> void:
	var r := _with_squad(SEED)
	var s = r[0]
	var sqs: Array = r[2]
	var scr = _screen(t, s)
	scr.show_tab(ArmyScreen.T_SUPPLY)
	if not sqs.is_empty():
		var l = _find(scr, "Supply_%d" % int(sqs[0]))
		t.check(l != null and String(l.text).find("food") >= 0, "supply row with food days")
	scr.show_tab(ArmyScreen.T_RAIDS)
	t.check(scr.body.get_child_count() > 0, "raids tab builds")
	scr.show_tab(ArmyScreen.T_DEFENCES)
	var n := 0
	for row in Defs.catalog_army():
		if _find(scr, "Place_%s" % row.id) != null:
			n += 1
	t.check(n == Defs.catalog_army().size(), "one Place button per catalog row (%d)" % n)
	var got := []
	scr.place.connect(func(k): got.append(k))
	var pal = _find(scr, "Place_palisade")
	if pal != null and not pal.disabled:
		pal.pressed.emit()
	t.check(got == ["palisade"], "Place palisade emits place(\"palisade\") (%s)" % [got])
	t.check(String(ArmyScreen._compass([10, 0], [10, 50])) == "north" and String(ArmyScreen._compass([60, 50], [10, 50])) == "east",
		"compass: up = north, +x = east")
	scr.queue_free()

## war-l6: the list of towns he holds looks at the army once, however many there are.
class CountTowns extends "res://sim/civs/held_towns.gd":
	var looks := 0
	func guards(p_sim) -> Dictionary:
		looks += 1
		return super(p_sim)

func test_army_screen_towns_one_look(t) -> void:
	var s = preload("res://tests/test_civ_war.gd")._world(t)[0]
	if s == null:
		return
	var h = CountTowns.new()
	h.bind(s.civs)
	s.held_towns = h
	var sets: Array = []
	for cid in s.civs.civs.size():
		sets.append_array(s.civs.civs[cid].settlements)
	sets = sets.slice(0, 4)
	for sid in sets:
		var r := {}
		for k in h.K_INT:
			r[k] = 0
		for k in h.K_ARR:
			r[k] = []
		r.sid = sid
		r.civ = int(s.civs.sets[sid].civ)
		h.rows[sid] = r
	var rows: Array = ArmyScreen.town_rows(s, 0)
	t.check(rows.size() == 4 and h.looks == 1, "%d towns, %d looks at the army" % [rows.size(), h.looks])
	h.looks = 0
	for e in rows:
		var f: Dictionary = h.info(s, e.sid)
		t.check(e.text.contains("%d soldiers there, %d needed" % [f.men, f.need]), e.text)

func scene_test_army_screen_relations(t) -> void:
	var s = Sim.new()
	s.new_game(SEED)
	s.step()
	var p = s.add_player("Sam", "Free Folk", 1)
	t.check(p != null and s.players.size() == 2, "a second player joined")
	s.relations.pvp_setting = true
	var scr = _screen(t, s)
	scr.show_tab(ArmyScreen.T_RELATIONS)
	var pv = _find(scr, "PvP")
	t.check(pv != null and String(pv.text).find("ON") >= 0, "PvP on shows ON (%s)" % [pv.text if pv != null else "-"])
	var rl = _find(scr, "Rel_1")
	t.check(rl != null and String(rl.text).find("Sam") >= 0, "a row for player 2 by name")
	t.check(_find(scr, "MyProtection") != null and String(_find(scr, "MyProtection").text).find("left") >= 0,
		"my protection time left shows (fresh colony)")
	# lane pacts: the row says how the two stand, and follows a change at once
	for i in 2:
		s.relations.cols[i * s.relations.K_N + s.relations.K_PROT_UNTIL] = s.tick       # the opening protection is over
	s._rel_sync()
	scr._process(1.0)
	t.check(String(_find(scr, "Rel_1").text).contains("HOSTILE"), "at war: '%s'" % _find(scr, "Rel_1").text)
	for st in [[1, "Peace"], [2, "Allies"]]:
		s.relations.pact(1, 0, "offer", st[0], s.tick)
		s.relations.pact(0, 1, "accept", st[0], s.tick)
		s._rel_sync()
		scr._process(1.0)
		var tx := String(_find(scr, "Rel_1").text)
		t.check(tx.contains(st[1]) and not tx.contains("HOSTILE") and not tx.contains("ends in"), "%s: '%s'" % [st[1], tx])
	s.relations.pact(0, 1, "break", 2, s.tick)
	scr._process(1.0)
	t.check(String(_find(scr, "Rel_1").text).contains("Allies   ends in "), "ending: '%s'" % _find(scr, "Rel_1").text)
	s.relations.pvp_setting = false
	scr._process(1.0)
	pv = _find(scr, "PvP")
	t.check(pv != null and String(pv.text).find("OFF") >= 0, "PvP off shows OFF after a refresh")
	scr.queue_free()

func scene_test_army_screen_closed_does_no_work(t) -> void:
	var r := _with_squad(SEED)
	var s = r[0]
	var scr = _screen(t, s)
	scr.show_tab(ArmyScreen.T_DEFENCES)
	var b0: int = scr.builds
	scr._process(1.0)
	scr._process(1.0)
	t.check(scr.builds == b0, "open, nothing changed: refresh runs but no rebuild (%d -> %d)" % [b0, scr.builds])
	scr.close()
	t.check(not scr.is_processing(), "closed: not processing")
	var r0: int = scr.refreshes
	var b1: int = scr.builds
	for i in 5:
		s.step()
		scr._process(1.0)
	t.check(scr.refreshes == r0 and scr.builds == b1, "closed: no refresh, no rebuild")
	scr.open(s)
	t.check(scr.is_processing() and scr.refreshes == r0 + 1, "reopen: processing again, one refresh")
	scr.queue_free()
