extends RefCounted
## SPACE pad on the screen: game/space_view.gd (pad, rocket, arms, fuel, lit windows, lamps), the pictures' rules, the
## icons, the Build dock row and ui/pad_panel.gd pressed through its real buttons, its words checked against the sim.

const Defs = preload("res://sim/defs.gd")
const Pad = preload("res://sim/space/pad.gd")
const Rig = preload("res://tests/test_space_pad.gd")
const Contract = preload("res://ui/contract.gd")
const TechScreen = preload("res://ui/tech_screen.gd")
const ColonyHud = preload("res://ui/colony_hud.gd")
const ColonyView = preload("res://game/colony_view.gd")
const SpaceView = preload("res://game/space_view.gd")
const SpaceArt = preload("res://game/art/space_art.gd")
const Art = preload("res://game/art/art.gd")

static func _view(s):
	SpaceView.finish()
	var cv = ColonyView.new()
	cv.sim = s
	cv.ysort = Node2D.new()
	cv.shadows = Node2D.new()
	return cv

static func _drop(cv) -> void:
	cv.reset()
	cv.ysort.free()
	cv.shadows.free()
	cv.free()

static func _rk(b: Dictionary, step: int, n: int) -> void:
	b["rk"] = {"s": step, "n": n}

func test_pad_view_steps(t) -> void:
	var s = Rig._town(0, false)
	var b: Dictionary = Rig._pad(s)
	var id := int(b.id)
	var cv = _view(s)
	var full := int(Defs.build_of(b)) * 100
	b.done = false
	for i in 3:
		b.progress = full * (2 * i + 1) / 6
		cv._update_building(b)
		var r: Dictionary = cv.space_view._pads[id]
		t.check(r.s.get_meta("n") == "pad.b%d" % (i + 1), "site step %d shows %s" % [i + 1, r.s.get_meta("n")])
		t.check(r.sh.get_meta("n") == "pad.b%d.shadow" % (i + 1), "its shadow")
		t.check(not cv.port_views.has("space:%d" % id), "no lamps on a site")
	b.progress = full
	b.done = true
	cv._update_building(b)
	var q: Dictionary = cv.space_view._pads[id]
	t.check(q.s.get_meta("n") == "pad" and q.rk == null, "the finished pad, no rocket")
	t.check(q.s.position == cv._building_foot(b) and q.s.offset == -Vector2(SpaceArt.PAD_O), "it stands on the building's foot")
	t.check(q.s.texture.get_size() == Vector2(SpaceArt.PAD_SIZE), "the pad's own picture")
	var pv: Dictionary = cv.port_views["space:%d" % id]
	t.check(pv.lamps.size() == SpaceArt.lights("pad").size(), "%d lamps on the empty pad" % pv.lamps.size())
	_drop(cv)

func test_pad_view_rocket(t) -> void:
	var s = Rig._town(0, false)
	var b: Dictionary = Rig._pad(s)
	var id := int(b.id)
	var cv = _view(s)
	_rk(b, 0, 0)
	cv._update_building(b)
	var r: Dictionary = cv.space_view._pads[id]
	t.check(r.arms.visible and not r.rk.visible and not r.fuel.visible, "0%: arms, no rocket yet")
	var last := 1000
	for at in [[0, 5], [1, 5], [2, 4], [3, 7]]:
		_rk(b, at[0], at[1])
		cv._update_building(b)
		var top := int(r.rk.region_rect.position.y)
		t.check(r.rk.visible and r.rk.region_enabled and top < last, "%d%%: it grew (top row %d)" % [Pad.built_pct(b), top])
		t.check(int(r.rk.offset.y) + int(r.rk.region_rect.size.y) == SpaceArt.ROCKET_SIZE.y - SpaceArt.ROCKET_O.y, "its feet stay put")
		last = top
	_rk(b, 4, 0)
	cv._update_building(b)
	t.check(not r.rk.region_enabled and r.fuel.visible and r.fuel.is_playing(), "whole, and the fuel hoses are on")
	t.check(r.fuel.sprite_frames.get_frame_count("fill") == 4, "four pictures of the fuelling")
	var order: Array = []
	for n in [r.rs, r.rk, r.arms, r.fuel]:
		order.append(n.get_index())
	t.check(order == [0, 1, 2, 3], "shadow, rocket, arms, hoses in this order %s" % [order])
	var lamps: Array = cv.port_views["space:%d" % id].lamps
	t.check(lamps.size() == SpaceArt.lights("pad").size() + SpaceArt.lights("rocket").size(), "the rocket's own lamps too")
	_rk(b, 5, 0)
	cv._update_building(b)
	t.check(r.rk.visible and not r.fuel.visible, "ready: the hoses are off")
	var work: int = r.look
	cv.space_view.mask.dirty = false
	cv._update_building(b)
	t.check(r.look == work and not cv.space_view.mask.dirty, "no change, no work")
	t.check(cv.space_view.mask.more[id].size() == 3, "pad, rocket and arms may shine at night")
	t.check(cv.levels_view.lit_any(), "a pad alone switches the lit windows on, with no levelled building in town")
	b.erase("rk")
	cv._update_building(b)
	t.check(not r.rk.visible and not r.arms.visible, "the rocket left")
	cv._free_building(id)
	t.check(cv.space_view._pads.is_empty() and cv.space_view.mask.more.is_empty() and not cv.port_views.has("space:%d" % id),
		"a pad taken down leaves nothing behind")
	_drop(cv)

func test_pad_art_and_dock(t) -> void:
	var art = Art.get_set()
	for k in ["icon/launch_pad", "icon/rocket"]:
		t.check(art.regions.has(k), "%s is in the atlas" % k)
	t.check(TechScreen.node_icon("rocketry") == "icon/launch_pad", "Rocketry's card: %s" % TechScreen.node_icon("rocketry"))
	t.check(TechScreen.node_icon("space_flight") == "icon/rocket", "Space flight's card")
	SpaceView.finish()
	t.check(SpaceView.ghost().size() == 2 and SpaceView.ghost()[1] == -Vector2(SpaceArt.PAD_O), "the pad in the hand")
	var row := {}
	for e in Contract.catalog_transport():
		if e.id == "launch_pad":
			row = e
	t.check(not row.is_empty() and row.tech == "rocketry" and row.size == Vector2i(5, 5), "the Build dock's row")
	var s = Rig._sim()
	t.check(Contract.transport_shown(s, "launch_pad"), "shown once Rocketry is known")
	s.colony.tech.done.erase("rocketry")
	t.check(Contract.locked_text(s, "launch_pad") == "Research Rocketry first", "locked: %s" % Contract.locked_text(s, "launch_pad"))

func scene_test_pad_panel(t) -> void:
	var s = Rig._town(4, true)
	var b: Dictionary = Rig._pad(s)
	var id := int(b.id)
	var hud = ColonyHud.new()
	t.root.add_child(hud)
	var sent: Array = []
	hud.command.connect(func(cmd: Dictionary): sent.append(cmd))
	hud.show_building(s, id)
	var p = hud.pad_row
	t.check(p.visible and p.info.text == "No rocket on the pad.", "empty pad: %s" % p.info.text)
	t.check(p.needs.text.begins_with("A rocket takes ") and p.needs.text.contains("48 steel"),
		"what a rocket takes: %s" % p.needs.text)
	t.check(p.needs.text.contains("8 engines"), "more than one engine: %s" % p.needs.text)
	t.check(Contract.amount(1, Defs.Res.ENGINE) == "1 engine" and Contract.amount(2, Defs.Res.ENGINE) == "2 engines" and Contract.amount(2, Defs.Res.STEEL) == "2 steel"
		and Contract.amount(2, Defs.Res.PARTS) == "2 parts" and Contract.amount(1, Defs.Res.PARTS) == "1 part", "one and many")
	print("space pad: needs line '%s'" % p.needs.text)
	t.check(p.build_btn.visible and not p.build_btn.disabled and not p.stop_btn.visible, "Build a rocket can be pressed")
	s.colony.tech.done.erase("space_flight")
	hud.show_building(s, id)
	t.check(p.build_btn.disabled and p.why.text == "Research Space flight first.", "not without the research: %s" % p.why.text)
	s.colony.tech.done["space_flight"] = true
	hud.show_building(s, id)
	p.build_btn.pressed.emit()
	t.check(sent.size() == 1 and sent[0].type == "space_rocket" and sent[0].pad == id and sent[0].on == true, "it sends the order %s" % [sent])
	Rig._cmd(s, sent[0])
	hud.show_building(s, id)
	t.check(Pad.state(b) == Pad.BUILDING and p.info.text == "Rocket: 0% built. Now: frame.", "being built: %s" % p.info.text)
	t.check(p.why.text == Pad.why(s, b), "the reason is the sim's: '%s'" % p.why.text)
	for st in [[0, 5], [1, 2], [2, 7], [3, 1]]:
		_rk(b, st[0], st[1])
		hud.show_building(s, id)
		t.check(p.info.text.contains("%d%% built" % Pad.built_pct(b)) and int(p.bar.value) == Pad.built_pct(b), p.info.text)
		for e in Pad.to_go(b):
			t.check(p.needs.text.contains(Contract.amount(int(e[1]), int(e[0]))), "%s in '%s'" % [Contract.amount(int(e[1]), int(e[0])), p.needs.text])
	p.stop_btn.pressed.emit()
	t.check(sent.size() == 1 and p.yes_btn.visible and p.sure.visible and not p.stop_btn.visible, "the first press asks")
	p.no_btn.pressed.emit()
	t.check(p.stop_btn.visible and not p.yes_btn.visible and sent.size() == 1, "Keep building sends nothing")
	p.stop_btn.pressed.emit()
	p.yes_btn.pressed.emit()
	t.check(sent.size() == 2 and sent[1].on == false, "Stop it sends the stop")
	Rig._cmd(s, sent[1])
	hud.show_building(s, id)
	t.check(not b.has("rk") and p.build_btn.visible, "the pad is empty again")
	_rk(b, 4, 3)
	hud.show_building(s, id)
	t.check(p.info.text == "Rocket built. Fuel: 25%." and not p.stop_btn.visible and not p.build_btn.visible, "fuel: %s" % p.info.text)
	_rk(b, 5, 0)
	hud.show_building(s, id)
	t.check(p.info.text == "Ready to load." and not p.bar.visible and p.needs.text == "" and p.why.text == "", "ready: %s" % p.info.text)
	for w in s.colony.buildings:
		if w.kind == "warehouse":
			hud.show_building(s, int(w.id))
			t.check(not p.visible, "no rocket lines on another building")
	hud.queue_free()
