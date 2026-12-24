extends RefCounted
## Lane reach-2: "Add boat" / "Add plane" on a line in the lines window (ui/transport/lines_panel.gd). The row's own
## button is pressed in a real Sim and what the row says is compared with what the sim holds: the price, the count, and
## for each grey state the sim's own refusal event for the same command.

const Sim = preload("res://sim/sim.gd")
const Defs = preload("res://sim/defs.gd")
const Commands = preload("res://sim/commands.gd")
const Transport = preload("res://sim/transport/transport.gd")
const Lines = preload("res://sim/transport/lines.gd")
const DT = preload("res://sim/transport/defs_transport.gd")
const LinesPanel = preload("res://ui/transport/lines_panel.gd")

const SEED := 6330
const A := Vector2i(1000, 500)
const B := Vector2i(1400, 500)

## The water route is not under test here: every leg is open.
class OpenWater:
	extends RefCounted
	func validate(_world, _pts: Array, _deep_ok: bool, _max_len: int) -> int:
		return Lines.R_OK
	func length_of(_world, pts: Array) -> int:
		return pts.size()

static func _stock(s, vk: int, times: int) -> void:
	for e in DT.vdef(vk).cost:
		s.colony.stock[int(e[0])] = int(e[1]) * times + int(s.colony.stock_reserved[int(e[0])])

## [sim, line id]: two of my ports and one line of `vk` between them, one vessel on it.
static func _with_line(t, port_kind: int, vk: int) -> Array:
	var s = Sim.new()
	s.new_game(SEED)
	s.transport = Transport.new()
	s.transport.water = OpenWater.new()
	var a: int = s.transport.add_port(s, 0, port_kind, 0, A, A + Vector2i(0, 1), 0, false)
	var b: int = s.transport.add_port(s, 0, port_kind, 0, B, B + Vector2i(0, 1), 0, false)
	_stock(s, vk, 1)
	var rc: int = s.transport.apply_line(s, 0, {"a": a, "b": b, "v": vk, "res": [], "dir": 0, "n": 1,
		"pts": [[A.x, A.y], [B.x, B.y]]})
	t.check(rc == Lines.R_OK, "the first line opens (%s)" % Lines.reason_text(rc, vk))
	var ls: Array = s.transport.lines_of(0)
	return [s, int(ls[0].id) if ls.size() > 0 else 0]

static func _redraw(p) -> void:
	p._list_key = ""
	p._refresh_list()

static func _on_line(s, lid: int) -> int:
	var n := 0
	for v in s.transport.vessels_of(0):
		n += 1 if s.transport.works_on(v, lid) else 0
	return n

## What the sim posts when the same command reaches it now.
static func _sim_says(s, lid: int, want: String) -> bool:
	s.events.clear()
	s.colony.events.clear()
	s.enqueue(Commands.vessel(int(s.tick), lid))
	s.step()
	return want in (s.events + s.colony.events).map(func(e): return String(e))

func _add_on(t, port_kind: int, vk: int, word: String) -> void:
	var w := _with_line(t, port_kind, vk)
	var s = w[0]
	var lid: int = w[1]
	if lid == 0:
		return
	var p = LinesPanel.new()
	t.root.add_child(p)
	var sent: Array = []
	p.command.connect(func(c): sent.append(c); s.enqueue(c))
	p.open(s)
	var row = p.list_box.get_node_or_null("Line_%d" % lid)
	t.check(row != null, "%s: the line has a row" % word)
	if row == null:
		p.free()
		return
	var add: Button = row.get_node("Buttons/Add")
	var note: Label = row.get_node("AddNote")
	t.check(add.is_visible_in_tree() and row.get_node("Buttons/Delete").is_visible_in_tree(), "%s: Add stands beside Delete line" % word)

	# nothing in store: grey, with the sim's own words
	for e in DT.vdef(vk).cost:
		s.colony.stock[int(e[0])] = 0
	_redraw(p)
	var why := "%s." % Lines.reason_text(Lines.R_COST, vk)
	t.check(add.disabled and note.text.ends_with(why), "%s: no materials: grey, '%s'" % [word, note.text])
	t.check(_sim_says(s, lid, why) and _on_line(s, lid) == 1, "%s: the sim refuses with the same words" % word)

	# fill the berths of the home port one press at a time
	var berths := int(s.transport.port(int(s.transport.line(lid).a)).berths)
	t.check(berths >= 2, "%s: the port has room for a second (%d)" % [word, berths])
	for n in range(2, berths + 1):
		_stock(s, vk, 2)
		_redraw(p)
		t.check(not add.disabled and add.text == "Add %s" % word, "%s: the button is lit ('%s')" % [word, add.text])
		var before: Array = s.colony.stock.duplicate()
		for e in DT.vdef(vk).cost:
			t.check(note.text.contains("%d %s" % [int(e[1]), String(Defs.RES_NAMES[int(e[0])])]), "%s: the row names the price %d %s ('%s')" % [
				word, int(e[1]), Defs.RES_NAMES[int(e[0])], note.text])
		sent.clear()
		add.pressed.emit()
		t.check(sent.size() == 1 and String(sent[0].type) == "vessel" and int(sent[0].line) == lid, "%s: one press sends one command (%s)" % [word, sent])
		_redraw(p)
		t.check(add.disabled and add.text == "Adding...", "%s: it waits for the sim ('%s')" % [word, add.text])
		add.pressed.emit()
		t.check(sent.size() == 1, "%s: a second press while it waits sends nothing" % word)
		s.step()
		t.check(_on_line(s, lid) == n, "%s: the sim holds %d on the line (%d)" % [word, n, _on_line(s, lid)])
		for e in DT.vdef(vk).cost:
			t.check(int(before[int(e[0])]) - int(s.colony.stock[int(e[0])]) == int(e[1]), "%s: paid %d %s" % [word, int(e[1]), Defs.RES_NAMES[int(e[0])]])
		_redraw(p)
		t.check(row.get_node("Text").text.contains("%d %ss (" % [n, p.vessel_name(vk).to_lower()]), "%s: the row counts %d ('%s')" % [
			word, n, row.get_node("Text").text])

	# every berth taken: grey, with the sim's own words
	_stock(s, vk, 2)
	_redraw(p)
	why = "%s." % Lines.reason_text(Lines.R_BERTHS, vk)
	t.check(add.disabled and add.text == "Add %s" % word and note.text.ends_with(why), "%s: port full: grey, '%s'" % [word, note.text])
	t.check(_sim_says(s, lid, why) and _on_line(s, lid) == berths, "%s: the sim refuses with the same words" % word)
	p.free()

func scene_test_reach2_add_boat(t) -> void:
	_add_on(t, DT.P_DOCK, DT.V_BARGE, "boat")

func scene_test_reach2_add_plane(t) -> void:
	_add_on(t, DT.P_AIRPORT, DT.V_CARGO_PLANE, "plane")

## Lane reach-fix: goods the families own are in the stores but not the town's to spend. `short` units of every material
## of `vk` are missing from the town's own share, and the families hold plenty.
static func _share(s, vk: int, short: int) -> void:
	var c = s.colony
	var hid := int(c.cit.hh.ids()[0])
	for e in DT.vdef(vk).cost:
		var r := int(e[0])
		c.cit.pub[r] = int(e[1]) - short
		c.cit.hh.add_claim(hid, r, 500 - int(c.cit.hh.claim(hid, r)))
		var all: int = c.cit.pub[r]
		for h in c.cit.hh.ids():
			all += int(c.cit.hh.claim(h, r))
		c.stock[r] = all
		c.stock_reserved[r] = 0

func scene_test_only_the_towns_share_pays(t) -> void:
	var vk := DT.V_CARGO_PLANE
	var s = Sim.new()
	Sim.citizens_new_worlds = true
	s.new_game(SEED)
	Sim.citizens_new_worlds = false
	s.step()                                         # the landing party arrives on the first step
	t.check(s.colony.cit != null and s.colony.cit.hh.ids().size() > 0, "a town with families")
	if s.colony.cit == null or s.colony.cit.hh.ids().size() == 0:
		return
	s.transport = Transport.new()
	var a: int = s.transport.add_port(s, 0, DT.P_AIRPORT, 0, A, A + Vector2i(0, 1), 0, false)
	var b: int = s.transport.add_port(s, 0, DT.P_AIRPORT, 0, B, B + Vector2i(0, 1), 0, false)
	var p = LinesPanel.new()
	t.root.add_child(p)
	p.command.connect(func(c): s.enqueue(c))
	var cost := "%s." % Lines.reason_text(Lines.R_COST, vk)
	# Open line
	_share(s, vk, 1)
	t.check(s.colony.cit.check_ledger() == "", "the ledger adds up")
	p.open(s, a)
	p.v_pick.select(p.vkinds.find(vk))
	p._vessel_changed()
	t.check(p.send_btn.disabled and p.preview.text == cost, "one short in the town's share: Open line is grey ('%s')" % p.preview.text)
	_share(s, vk, 0)
	p._restate()
	t.check(not p.send_btn.disabled, "just enough: Open line is lit ('%s')" % p.preview.text)
	p.send()
	s.step()
	var ls: Array = s.transport.lines_of(0)
	t.check(ls.size() == 1 and int(ls[0].b) == b, "and the sim opens it")
	if ls.is_empty():
		p.free()
		return
	# Add plane
	var lid := int(ls[0].id)
	_share(s, vk, 1)
	_redraw(p)
	var add: Button = p.list_box.get_node("Line_%d/Buttons/Add" % lid)
	var note: Label = p.list_box.get_node("Line_%d/AddNote" % lid)
	t.check(add.disabled and note.text.ends_with(cost), "one short in the town's share: Add plane is grey ('%s')" % note.text)
	t.check(_sim_says(s, lid, cost) and _on_line(s, lid) == 1, "the sim refuses with the same words")
	_share(s, vk, 0)
	_redraw(p)
	t.check(not add.disabled, "just enough: Add plane is lit ('%s')" % note.text)
	add.pressed.emit()
	s.step()
	t.check(_on_line(s, lid) == 2, "and the sim adds it (%d)" % _on_line(s, lid))
	p.free()

## Lane reach-fix: a port taken down while the window is open leaves the pickers, one built joins them.
func scene_test_port_gone_while_open(t) -> void:
	var s = Sim.new()
	s.new_game(SEED)
	s.transport = Transport.new()
	var ids: Array = []
	for i in 3:
		var at := A + Vector2i(200 * i, 0)
		ids.append(s.transport.add_port(s, 0, DT.P_AIRPORT, 9101 + i, at, at + Vector2i(0, 1), 0, false))
	_stock(s, DT.V_CARGO_PLANE, 1)
	var p = LinesPanel.new()
	t.root.add_child(p)
	p.open(s, ids[2])
	p.to_pick.select(1)
	p._ports_changed(false)
	p._process(0.0)
	t.check(int(p._port_at(p.from_pick).id) == ids[2] and int(p._port_at(p.to_pick).id) == ids[1], "third to second is picked")
	s.transport.remove_port(s, 9102)
	p._process(0.0)
	t.check(p.from_pick.item_count == 2 and p.to_pick.item_count == 2, "the port that is gone is no longer offered (%d, %d)" % [p.from_pick.item_count, p.to_pick.item_count])
	t.check(int(p._port_at(p.from_pick).get("id", 0)) == ids[2], "From stays")
	t.check(int(p._port_at(p.to_pick).get("id", 0)) == ids[0], "To is a port that stands")
	var cmd: Dictionary = p.build_cmd()
	t.check(int(cmd.a) == ids[2] and int(cmd.b) == ids[0], "and so is the line it would open (%s)" % cmd)
	s.transport.remove_port(s, 9103)
	p._process(0.0)
	t.check(p.from_pick.item_count == 1 and p.send_btn.disabled and p.preview.text == "Build a second port to open a line.", "one left: '%s'" % p.preview.text)
	var c := A + Vector2i(700, 0)
	var fresh: int = s.transport.add_port(s, 0, DT.P_AIRPORT, 9110, c, c + Vector2i(0, 1), 0, false)
	p._process(0.0)
	t.check(p.from_pick.item_count == 2 and int(p._port_at(p.to_pick).get("id", 0)) == fresh, "a new one joins")
	p.free()

## A press the sim never answers (the other machine refused it) does not leave the button waiting for ever.
func scene_test_reach2_add_wait_ends(t) -> void:
	var w := _with_line(t, DT.P_DOCK, DT.V_BARGE)
	var s = w[0]
	var p = LinesPanel.new()
	t.root.add_child(p)
	p.open(s)
	_stock(s, DT.V_BARGE, 2)
	_redraw(p)
	var add: Button = p.list_box.get_node("Line_%d/Buttons/Add" % int(w[1]))
	add.pressed.emit()
	t.check(add.disabled or p._add_sent.size() == 1, "waiting after the press")
	s.tick += LinesPanel.PENDING_TICKS
	_redraw(p)
	t.check(not add.disabled and add.text == "Add boat", "lit again after the wait ('%s')" % add.text)
	p.free()

# --- Shell a spot (army_order "fire_area"): the Shell button of the M map's ARMY panel ----------------------------

const MO = preload("res://tests/test_map_overlays.gd")
const MC = preload("res://tests/test_map_command_ui.gd")
const AS = preload("res://tests/test_army_screen.gd")
const CA = preload("res://sim/army/commands_army.gd")
const OA = preload("res://sim/army/orders_army.gd")
const AD = preload("res://sim/army/army_defs.gd")
const Chips = preload("res://ui/squad_chips.gd")
const Overlay = preload("res://ui/map_overlays.gd")

class ToastHud:
	extends RefCounted
	var said: Array = []
	func toast(m) -> void:
		said.append(String(m))

class ToastMain:
	extends Node
	var map_view = null
	var camera = null
	var chunks = null
	var zoom := 1.0
	var hud = null

## Two militia squads and a mortar squad of mine: the button and the K key arm the tool, a click on the map sends one
## order to the mortar squad only, the sim shells that tile, the rows say "shell", and another order ends it.
func scene_test_reach2_shell_a_spot(t) -> void:
	var r: Array = MC.new()._rig2(t)
	var rig: Array = r[0]
	var foot: Array = r[1]
	if foot.size() < 2:
		t.check(false, "rig: two squads of mine (%s)" % [foot])
		MO._free(rig)
		return
	var s = rig[0]
	var ov = rig[2]
	var chips = rig[3]
	var got: Array = rig[5]
	var hud := ToastHud.new()
	var m := ToastMain.new()
	m.map_view = rig[4].map_view
	m.hud = hud
	t.root.add_child(m)
	ov.main = m
	var ux: int = s.army.x[int(rig[6])] / Defs.SUB
	var uy: int = s.army.y[int(rig[6])] / Defs.SUB
	AS._apply_now(s, [CA.army_spawn(0, "mortar", AD.Faction.PLAYER, posmod(ux + 3, Defs.WORLD_W), uy, 2)])
	s.step()
	var guns := -1
	for q in s.army.squads.n:
		if s.army.squads.is_live(q) and int(s.army.squads.faction[q]) == AD.player_faction(0) and not foot.has(q):
			guns = q
	t.check(guns >= 0, "a mortar squad of mine stands beside them")
	chips.refresh()
	var P = ov.panel
	P.refresh()

	# no big gun picked: the button says why and arms nothing
	chips.set_selection(foot)
	got.clear()
	P.click("tool:shell", false)
	t.check(ov.active_tool() == "" and hud.said == [Overlay.NO_GUNS] and got.is_empty(), "foot soldiers only: refused with a reason (%s, '%s')" % [
		hud.said, ov.active_tool()])

	# everyone picked: the button arms it, pressed again it stops, K arms it too
	P.click("tool:all", false)
	P.click("tool:shell", false)
	t.check(ov.active_tool() == "shell" and ov.gun_squads() == [guns], "Shell arms for the mortar squad (%s, %s)" % [ov.active_tool(), ov.gun_squads()])
	P.click("tool:shell", false)
	t.check(ov.active_tool() == "", "pressed again it stops")
	t.check(ov.map_key(MO._key(KEY_K)) and ov.active_tool() == "shell", "K arms it")
	var want := Vector2i(posmod(ux + 8, Defs.WORLD_W), uy - 4)
	var at := MO._at(ov, want.x, want.y)
	ov.map_input(MO._btn(MOUSE_BUTTON_LEFT, true, at, true))
	ov.map_input(MO._btn(MOUSE_BUTTON_LEFT, false, at, true))
	t.check(got.size() == 1, "one click sends one order (%d)" % got.size())
	t.check(ov.active_tool() == "", "the tool closes after the click, Shift or not")
	if got.size() == 1:
		var c: Dictionary = got[0]
		t.check(c.op == "fire_area" and c.squads == [guns] and Vector2i(int(c.x), int(c.y)) == want and not bool(c.get("q", false)),
			"the mortar squad only, at the clicked tile, not queued (%s)" % [c])
		t.check(CA.validate(c) == "" and OA.validate(c) == "", "the sim takes it (%s / %s)" % [CA.validate(c), OA.validate(c)])
		c["by"] = 0
		AS._apply_now(s, [c])
		s.step()
	t.check(s.army.fire_area_tx(guns) == want.x and s.army.squads.op[guns] == AD.Op.FIRE_AREA, "the sim shells that tile (%d)" % s.army.fire_area_tx(guns))
	t.check(Chips.order_name(s.army, guns) == "shell", "the chip and the ARMY panel say shell ('%s')" % Chips.order_name(s.army, guns))
	for q in foot:
		t.check(Chips.order_name(s.army, q) != "shell", "squad %d keeps its own order" % q)

	# any other order ends it, as the hint says
	chips.set_selection([guns])
	got.clear()
	P.click("tool:hold", false)
	t.check(got.size() == 1, "Hold sends one order (%d)" % got.size())
	if got.size() == 1:
		got[0]["by"] = 0
		AS._apply_now(s, [got[0]])
		s.step()
	t.check(s.army.fire_area_tx(guns) < 0, "Hold ends the barrage")
	ov.main = rig[4]
	m.queue_free()
	MO._free(rig)
