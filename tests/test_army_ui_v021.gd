extends RefCounted
## v0.2.1 lane L16 (modern military UI): ui/army_cmds.gd (the command dicts), ui/army_screen.gd (Arms tab, class
## art, loadout picker, retrain, landmine row, the arms market host slot), ui/wall_inspector.gd + ui/map_overlays.gd
## (wall upgrade / cancel, bunker slots, gun rounds; the landmine tool) and game/army_view.gd (the v0.2.1 wall atlas
## cells). Scene tests reuse tests/test_army_screen.gd and tests/test_map_overlays.gd rigs (a real Sim). Checks read
## only what the UI emits or built; the sim is changed by the test itself, never by the UI.

const Defs = preload("res://sim/defs.gd")
const AD = preload("res://sim/army/army_defs.gd")
const B = preload("res://sim/army/barracks.gd")
const Arms = preload("res://sim/army/arms.gd")
const Walls = preload("res://sim/army/walls.gd")
const Colony = preload("res://sim/colony.gd")
const Cmd = preload("res://ui/army_cmds.gd")
const CA = preload("res://sim/army/commands_army.gd")
const ArmyScreen = preload("res://ui/army_screen.gd")
const WallInspector = preload("res://ui/wall_inspector.gd")
const AV = preload("res://game/army_view.gd")
const AS = preload("res://tests/test_army_screen.gd")
const MO = preload("res://tests/test_map_overlays.gd")

const SEED := 6161

# --- pure ---------------------------------------------------------------------------------------------------

func test_army_cmds_dicts(t) -> void:
	var a := Cmd.arms_add(7, Arms.Arms.RIFLE, 12, 4)
	t.check(a == {"type": "arms_order", "tick": 7, "op": "add", "item": Arms.Arms.RIFLE, "n": 12, "keep": 4},
		"arms_order add keys (%s)" % [a])
	t.check(Cmd.arms_remove(7, 2) == {"type": "arms_order", "tick": 7, "op": "remove", "row": 2}, "arms_order remove")
	t.check(Cmd.arms_reorder(7, 2, 1) == {"type": "arms_order", "tick": 7, "op": "reorder", "row": 2, "to": 1},
		"arms_order reorder")
	t.check(Cmd.arms_keep(7, 0, 5) == {"type": "arms_order", "tick": 7, "op": "keep", "row": 0, "keep": 5}, "arms_order keep")
	var r := Cmd.retrain(7, [3, 4], "rifleman")
	t.check(r.type == "retrain" and r.ids == [3, 4] and r.cls == "rifleman" and int(r.tick) == 7, "retrain (%s)" % [r])
	var l := Cmd.loadout(7, 1, ["archer", "militia"])
	t.check(l.type == "squad_set" and int(l.sq) == 1 and l.key == "loadout" and l.value == ["archer", "militia"],
		"loadout goes through squad_set (%s)" % [l])
	t.check(Cmd.wall_upgrade(7, 10, 11, "bunker") == {"type": "wall_upgrade", "tick": 7, "x": 10, "y": 11, "to": "bunker"},
		"wall_upgrade")
	t.check(Cmd.wall_upgrade_cancel(7, 10, 11) == {"type": "wall_upgrade_cancel", "tick": 7, "x": 10, "y": 11},
		"wall_upgrade_cancel")
	var m := Cmd.mine(7, 10, 11)
	t.check(m.type == Cmd.CMD_MINE and int(m.x) == 10 and int(m.y) == 11, "landmine (%s)" % [m])
	# Reconcile with L11: the UI's dicts are exactly L11's constructors and pass its structural check.
	t.check(m == CA.mine(7, 10, 11) and CA.validate_v021(m) == "", "mine = L11 shape (%s)" % [m])
	var wu := Cmd.wall_upgrade(7, 10, 11, "bunker")
	t.check(wu == CA.wall_upgrade(7, 10, 11, "bunker") and CA.validate_v021(wu) == "", "wall_upgrade = L11 shape")
	t.check(CA.validate_v021(Cmd.wall_upgrade_cancel(7, 10, 11)) == "", "wall_upgrade_cancel passes L11 validate")
	for c in [Cmd.arms_remove(7, 2), Cmd.arms_reorder(7, 2, 1), Cmd.arms_keep(7, 0, 5), Cmd.retrain(7, [3], "militia")]:
		t.check(CA.validate_v021(c) == "", "L11 validate accepts %s (%s)" % [c, CA.validate_v021(c)])
	t.check(Cmd.CMD_MINE in CA.TYPES_V021 and Cmd.T_WALL_UPGRADE in CA.TYPES_V021, "type names are L11's")

func test_army_screen_retrain_rule(t) -> void:
	var mi := B.cls_index("militia")
	var ar := B.cls_index("archer")
	t.check(ArmyScreen.retrain_why(mi, mi) == "already that class", "same class is refused")
	t.check(ArmyScreen.retrain_why(-1, mi) != "", "no class picked is refused")
	var foot := ArmyScreen.foot_classes()
	t.check(foot.has(mi) and foot.has(ar), "militia and archer are foot classes (%s)" % [foot])
	for ci in foot:
		t.check(not B.is_crewed(ci) and not B.is_depot_cls(ci), "foot class %d has no crew and no depot" % ci)

func test_army_view_mod_cells(t) -> void:
	var seen := {}
	for st in 2:
		for mask in 16:
			seen[AV.mod_cell(Walls.CONCRETE, mask, st)] = true
		for kd in [Walls.BUNKER, Walls.MG_NEST, Walls.AT_GUN, -1]:
			seen[AV.mod_cell(kd, 0, st)] = true
	t.check(seen.size() == 40, "40 distinct cells: 32 concrete masks x stages + 4 defences x 2 stages (%d)" % seen.size())
	for c in seen:
		t.check(int(c) >= 0 and int(c) < AV.MOD_CELLS, "cell %d inside the atlas" % int(c))
	var r: Rect2 = AV.mod_rect(Walls.AT_GUN, 0, 1)
	t.check(r.size == Vector2(32, 56), "a cell is one wall sprite (%s)" % [r.size])
	t.check(WallInspector.pretty("mg_nest") == "MG nest" and WallInspector.pretty("concrete_wall") == "Concrete wall",
		"inspector names")

# --- Army screen -------------------------------------------------------------------------------------------

func scene_test_army_ui_arms_tab(t) -> void:
	var r := AS._with_barracks(SEED)
	var s = r[0]
	var c = s.colony
	c.arms.add(Arms.Arms.SPEAR, 0, 9)
	c.arms.add(Arms.Arms.BOW, 1, 4)
	var scr = AS.new()._screen(t, s)
	var got := []
	scr.command.connect(func(x): got.append(x))
	t.check(AS._find(scr, "Tab_Arms") != null, "an Arms tab button")
	scr.show_tab(ArmyScreen.T_ARMS)
	t.check(AS._find(scr, "Stock") != null, "the armoury stock grid")
	var sp = AS._find(scr, "Stock_%d" % Arms.Arms.SPEAR)
	t.check(sp != null, "a stock row for spears")
	t.check(scr.market_slot != null and scr.market_slot.name == "ArmsMarketPanel" and scr.market_slot.is_inside_tree(),
		"the arms market host slot is on the Arms tab")
	var slot = scr.market_slot
	scr.show_tab(ArmyScreen.T_SQUADS)
	scr.show_tab(ArmyScreen.T_ARMS)
	t.check(scr.market_slot == slot and is_instance_valid(slot) and slot.is_inside_tree(), "the host slot survives rebuilds")
	# Order dicts (the add row needs a workshop to make anything; the handler is what the button calls).
	scr._ord_item = Arms.Arms.RIFLE
	scr._ord_n = 20
	scr._ord_keep = 5
	scr._on_arms_add()
	scr._on_arms(Cmd.OP_REORDER, 2, 1)
	scr._on_arms(Cmd.OP_KEEP, 0, 10)
	scr._on_arms(Cmd.OP_REMOVE, 3, 0)
	t.check(got.size() == 4, "four order commands (%d)" % got.size())
	if got.size() == 4:
		t.check(str(got[0]) == str(Cmd.arms_add(s.tick, Arms.Arms.RIFLE, 20, 5)), "add (%s)" % [got[0]])
		t.check(str(got[1]) == str(Cmd.arms_reorder(s.tick, 2, 1)), "reorder (%s)" % [got[1]])
		t.check(str(got[2]) == str(Cmd.arms_keep(s.tick, 0, 10)), "keep (%s)" % [got[2]])
		t.check(str(got[3]) == str(Cmd.arms_remove(s.tick, 3)), "remove (%s)" % [got[3]])
	var go = AS._find(scr, "AddOrderGo")
	if go != null:
		got.clear()
		go.pressed.emit()
		t.check(got.size() == 1 and got[0].type == Cmd.T_ARMS_ORDER and got[0].op == Cmd.OP_ADD, "AddOrderGo emits an add")
	t.check(c.arms.total(Arms.Arms.SPEAR) == 9, "the screen did not touch the armoury")
	scr.queue_free()

func scene_test_army_ui_loadout_and_retrain(t) -> void:
	var r := AS._with_squad(SEED)
	var s = r[0]
	var sqs: Array = r[2]
	t.check(sqs.size() >= 1, "a recruited squad")
	if sqs.is_empty():
		return
	var q: int = sqs[0]
	var scr = AS.new()._screen(t, s)
	var got := []
	scr.command.connect(func(x): got.append(x))
	scr.show_tab(ArmyScreen.T_SQUADS)
	t.check(AS._find(scr, "PickRow") != null, "a class picker row")
	t.check(AS._find(scr, "Loadout_%d" % q) != null, "a loadout row for squad %d" % q)
	scr._pick = B.cls_index("archer")
	scr._refresh(true)
	var add = AS._find(scr, "SlotAdd_%d" % q)
	t.check(add != null and not add.disabled, "+ Archer slot button enabled")
	if add != null:
		add.pressed.emit()
	t.check(got.size() == 1 and got[0].type == "squad_set" and got[0].key == "loadout" and int(got[0].sq) == q
		and (got[0].value as Array).back() == "archer", "adding a slot sends the loadout (%s)" % [got])
	var nx = AS._find(scr, "PickNext")
	if nx != null:
		nx.pressed.emit()
	t.check(scr._pick != B.cls_index("archer"), "PickNext moves the class")
	# Retrain: militia -> a same-arm or later-era foot class.
	var mi := B.cls_index("militia")
	var to := -1
	for ci in ArmyScreen.foot_classes():
		if ArmyScreen.retrain_why(mi, ci) == "":
			to = ci
			break
	t.check(to >= 0, "some foot class takes retrained militia")
	if to >= 0:
		scr._pick = to
		scr._refresh(true)
		t.check(AS._find(scr, "Retrain_%d" % q) != null, "a Retrain button")
		got.clear()
		scr._on_retrain(q)
		t.check(got.size() == 1 and got[0].type == "retrain" and got[0].cls == String(B.CLASSES[to].id)
			and (got[0].ids as Array).size() >= 1, "retrain sends the squad's soldier ids (%s)" % [got])
	t.check(not s.colony.mil.lo.has(q), "the UI did not set the loadout itself")
	scr.queue_free()

func scene_test_army_ui_mine_row(t) -> void:
	var r := AS._with_barracks(SEED)
	var s = r[0]
	var scr = AS.new()._screen(t, s)
	var placed := []
	scr.place.connect(func(k): placed.append(k))
	scr.show_tab(ArmyScreen.T_DEFENCES)
	var b = AS._find(scr, "Place_landmine")
	t.check(b != null and b.disabled, "landmine row disabled with an empty armoury")
	s.colony.arms.add(Arms.Arms.LANDMINE, 0, 3)
	scr._refresh(true)
	b = AS._find(scr, "Place_landmine")
	t.check(b != null and not b.disabled, "enabled with 3 landmines")
	if b != null:
		b.pressed.emit()
	t.check(placed == [Cmd.TOOL_MINE], "it starts the landmine tool (%s)" % [placed])
	scr.queue_free()

# --- Map overlay: wall inspector + mine tool ---------------------------------------------------------------

## A free tile near home, at least 5 tiles out, no soldier on it.
static func _free_tile(s, ov) -> Vector2i:
	var c = s.colony
	for off: Vector2i in Colony._rings(14):
		if absi(off.x) + absi(off.y) < 5:
			continue
		var x := posmod(c.home.x + off.x, Defs.WORLD_W)
		var y: int = c.home.y + off.y
		if s._wall_tile_why(c, x, y) == "" and ov.unit_at(MO._at(ov, x, y), true) < 0:
			return Vector2i(x, y)
	return Vector2i(-1, -1)

func scene_test_army_ui_wall_inspector(t) -> void:
	var rig: Array = MO.new()._rig(t)
	var s = rig[0]
	var ov = rig[2]
	var m = rig[4]
	var got: Array = rig[5]
	var c = s.colony
	m.map_view.origin = Vector2(c.home)
	var p := _free_tile(s, ov)
	t.check(p.x >= 0, "a free tile near home")
	if p.x < 0:
		MO._free(rig)
		return
	var fac := AD.player_faction(0)
	t.check(c.walls.place(p.x, p.y, "tower", fac, 0) == "", "a tower placed by the test")
	var f := WallInspector.info(s, 0, p.x, p.y)
	t.check(String(f.why) != "", "bunker locked before Fortification (%s)" % f.why)
	c.tech.unlock("fortification")
	f = WallInspector.info(s, 0, p.x, p.y)
	t.check(String(f.why) == "", "unlocked: can upgrade (%s)" % f.why)
	t.check(int(f.kind) == Walls.TOWER and int(f.up_to) == Walls.BUNKER and int(f.pending) == -1,
		"tower -> bunker, none pending (%s)" % [f])
	t.check(int(f.slots) == 2 and int(f.garrison) == 0, "tower garrison 0/2")
	t.check(WallInspector.info(s, 1, p.x, p.y).is_empty(), "not shown for another player")
	t.check(ov.map_input(MO._btn(MOUSE_BUTTON_LEFT, true, MO._at(ov, p.x, p.y))), "left-click on my tower is used")
	var ins = ov.inspector
	t.check(ins.is_open() and ins.tile == p, "the inspector opens on it")
	t.check(ins.up_button.visible and ins.up_button.text.begins_with("Upgrade to Bunker"), "Upgrade button (%s)" % ins.up_button.text)
	ins.up_button.pressed.emit()
	t.check(got.size() == 1 and str(got[0]) == str(Cmd.wall_upgrade(s.tick, p.x, p.y, "bunker")), "wall_upgrade (%s)" % [got])
	# The sim takes the order (the test does it; the UI never does): pending + Cancel.
	t.check(c.walls.upgrade_order(c.stock, p.x, p.y, "bunker", 0) == "", "the test orders the upgrade")
	ins._last = ""
	ins._refresh()
	t.check(not ins.up_button.visible and ins.cancel_button.visible, "pending: Cancel, no Upgrade")
	t.check(ins.lines.text.contains("waiting for the crew"), "pending text (%s)" % ins.lines.text)
	ins.cancel_button.pressed.emit()
	t.check(got.size() == 2 and str(got[1]) == str(Cmd.wall_upgrade_cancel(s.tick, p.x, p.y)), "cancel (%s)" % [got.back()])
	t.check(int(c.walls.upgrade_pending_at(p.x, p.y)) == Walls.BUNKER, "the UI did not cancel it itself")
	# A finished bunker: 4 slots, no further upgrade.
	c.walls.upgrade_cancel(c.stock, p.x, p.y, 0)
	c.walls.upgrade(p.x, p.y, "bunker")
	f = WallInspector.info(s, 0, p.x, p.y)
	t.check(int(f.kind) == Walls.BUNKER and int(f.slots) == 4 and int(f.up_to) == -1, "bunker 4 slots (%s)" % [f])
	t.check(WallInspector.card_text(f).contains("Garrison 0/4 slots"), "bunker card line")
	t.check(ov.escape() and not ins.is_open(), "Esc closes the inspector")
	# A gun: rounds against its cap.
	var g := Vector2i(posmod(p.x + 2, Defs.WORLD_W), p.y)
	if s._wall_tile_why(c, g.x, g.y) == "" and c.walls.place(g.x, g.y, "mg_nest", fac, 0) == "":
		f = WallInspector.info(s, 0, g.x, g.y)
		t.check(int(f.gun_cap) > 0 and WallInspector.card_text(f).contains("Rounds 0/%d" % int(f.gun_cap)),
			"mg nest rounds/cap (%s)" % [f])
	# Clicking empty ground closes it and passes the click on.
	ov.map_input(MO._btn(MOUSE_BUTTON_LEFT, true, MO._at(ov, p.x, p.y)))
	var e := Vector2i(posmod(p.x, Defs.WORLD_W), p.y + 1)
	if c.walls.kind_at(e.x, e.y) < 0:
		t.check(not ov.map_input(MO._btn(MOUSE_BUTTON_LEFT, true, MO._at(ov, e.x, e.y))) and not ins.is_open(),
			"a click off the wall closes the card and passes through")
	MO._free(rig)

func scene_test_army_ui_mine_tool(t) -> void:
	var rig: Array = MO.new()._rig(t)
	var s = rig[0]
	var ov = rig[2]
	var m = rig[4]
	var got: Array = rig[5]
	var c = s.colony
	m.map_view.origin = Vector2(c.home)
	var p := _free_tile(s, ov)
	t.check(p.x >= 0, "a free tile near home")
	if p.x < 0:
		MO._free(rig)
		return
	var at := MO._at(ov, p.x, p.y)
	ov.start_place(Cmd.TOOL_MINE)
	t.check(ov.placing() == Cmd.TOOL_MINE, "the landmine tool starts (not a BUILDINGS_ARMY row)")
	ov.map_input(MO._move(at))
	ov.map_input(MO._btn(MOUSE_BUTTON_LEFT, true, at))
	ov.map_input(MO._btn(MOUSE_BUTTON_LEFT, false, at))
	t.check(got.is_empty(), "no landmines: nothing sent")
	t.check(ov._why == "no landmines in the armoury", "the label says why (%s)" % ov._why)
	ov.cancel_place()
	c.arms.add(Arms.Arms.LANDMINE, 0, 2)
	ov.start_place(Cmd.TOOL_MINE)
	ov.map_input(MO._move(at))
	ov.map_input(MO._btn(MOUSE_BUTTON_LEFT, true, at))
	ov.map_input(MO._btn(MOUSE_BUTTON_LEFT, false, at))
	t.check(got.size() == 1 and str(got[0]) == str(Cmd.mine(s.tick, p.x, p.y)), "one landmine command (%s)" % [got])
	t.check(ov.placing() == Cmd.TOOL_MINE, "the tool stays on for the next mine")
	t.check(ov.place_title(Cmd.TOOL_MINE) == "Landmine", "its label")
	t.check(c.arms.total(Arms.Arms.LANDMINE) == 2, "the UI spent nothing")
	ov.cancel_place()
	MO._free(rig)

# ---- small-6: the arrows that pick the class, on a phone ----

const GTheme = preload("res://ui/game_theme.gd")
const Phone = preload("res://ui/econ/econ_phone.gd")
const UL = preload("res://tests/test_ui_left.gd")

## The Squads tab laid out in a window of `vp`.
func _squads_at(t, s, vp: Vector2i) -> Array:
	var sv := SubViewport.new()
	sv.size = vp
	t.root.add_child(sv)
	var scr = ArmyScreen.new()
	sv.add_child(scr)
	scr.open(s)
	scr.show_tab(1)
	_lay(scr)
	return [sv, scr]

func _lay(scr) -> void:
	for i in 4:
		UL._scaled(scr)
		scr._process(0.3)
		UL._refit(scr)
		UL._sort(scr.root)

static func _pick_rects(scr) -> Array:
	var out := []
	for n: String in ["PickPrev", "PickName", "PickNext"]:
		out.append((AS._find(scr, n) as Control).get_global_rect())
	return out

func scene_test_small6_class_arrows_fit_a_finger(t) -> void:
	var keep: int = GTheme.ui_scale
	var s = AS._with_squad(SEED)[0]
	for vp: Vector2i in [Vector2i(320, 568), Vector2i(393, 852), Vector2i(844, 390)]:
		var at := _squads_at(t, s, vp)
		var scr = at[1]
		for turn in ArmyScreen.B.CLASSES.size():                       # as it opens, then after each press: the list is made anew
			var tap := GTheme.px(Phone.TAP_ART)
			var list: Rect2 = scr.scroll.get_global_rect()
			var rects := _pick_rects(scr)
			print("SAY small6 arrows %s press %d: %s, list %s, a finger is %d" % [vp, turn, rects, list, tap])
			for i in [0, 2]:
				t.check(rects[i].size.x >= tap and rects[i].size.y >= tap, "%s press %d: arrow %s is a finger wide (%d)" % [vp, turn, rects[i], tap])
			for i in 3:
				t.check(rects[i].position.x >= list.position.x and rects[i].end.x <= list.end.x, "%s press %d: %s lies in the list %s" % [vp, turn, rects[i], list])
				for j in i:
					t.check(not rects[i].intersects(rects[j]), "%s press %d: %s and %s side by side" % [vp, turn, rects[j], rects[i]])
			for c: Control in Phone.parts(AS._find(scr, "PickRow")).get_children():
				t.check(not c.is_visible_in_tree() or c.get_global_rect().end.x <= list.end.x, "%s press %d: %s %s ends in the list %s" % [vp, turn, c.name, c.get_global_rect(), list])
			for w: Array in UL._words(scr.panel):
				t.check(w[1].end.x <= vp.x and w[1].position.x >= 0, "%s press %d: '%s' %s is not pushed out" % [vp, turn, w[0], w[1]])
			var was: String = (AS._find(scr, "PickName") as Button).text
			(AS._find(scr, "PickNext") as Button).pressed.emit()
			_lay(scr)
			t.check((AS._find(scr, "PickName") as Button).text != was, "%s press %d: the arrow picks the next class" % [vp, turn])
		at[0].queue_free()
	GTheme.ui_scale = keep

## On a wide window nothing of the row moves: the arrows keep the 12 art px they are made with, also after a narrow one.
func scene_test_small6_class_arrows_on_a_desktop_stay(t) -> void:
	var keep: int = GTheme.ui_scale
	var s = AS._with_squad(SEED)[0]
	for vp: Vector2i in [Vector2i(1280, 720), Vector2i(1920, 1080)]:
		var at := _squads_at(t, s, vp)
		var scr = at[1]
		var was := _pick_rects(scr)
		print("SAY small6 desk row %s: %s" % [vp, was])
		var free := _small(scr)
		t.check(was[0].size.x == free and was[2].size.x == free, "%s: the arrows are as wide as made (%d): %s" % [vp, free, was])
		at[0].size = Vector2i(393, 852)
		_lay(scr)
		t.check(_pick_rects(scr)[0].size.x >= GTheme.px(Phone.TAP_ART), "%s made narrow: a finger wide" % vp)
		at[0].size = vp
		_lay(scr)
		t.check(_pick_rects(scr) == was, "%s wide again: %s, now %s" % [vp, was, _pick_rects(scr)])
		at[0].queue_free()
	GTheme.ui_scale = keep

## The width a button "<" of 12 art px has on its own.
static func _small(scr) -> float:
	var b := AS._find(scr, "PickPrev") as Button
	return maxf(GTheme.px(12), b.get_combined_minimum_size().x)
