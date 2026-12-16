extends RefCounted
## Lane army-ui: ui/squad_chips.gd (one chip per squad I own; the selection; Hold / Stop / Retreat). Scene tests: a
## real Sim with 3 recruited militia (tests/test_army_screen.gd helpers). Checks read the chips, the selection and
## the commands they emit; the orders are then applied to a sim to prove the sim takes them.

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const AD = preload("res://sim/army/army_defs.gd")
const OrdersArmy = preload("res://sim/army/orders_army.gd")
const AS = preload("res://tests/test_army_screen.gd")
const SquadChips = preload("res://ui/squad_chips.gd")
const GameTheme = preload("res://ui/game_theme.gd")
const GameMenuBar = preload("res://ui/menu_bar.gd")

const SEED := 6161

func _chips(t, s):
	var c = SquadChips.new()
	t.root.add_child(c)
	c.setup(s, 0)
	return c

func scene_test_chips_hidden_without_squads(t) -> void:
	var s = Sim.new()
	s.new_game(SEED)
	s.step()
	var c = _chips(t, s)
	t.check(not c.has_squads() and not c.root.visible, "no squads: no strip")
	t.check(c.layer == 6, "chips sit under full screens (8), the menu hint bubble (9) and toasts (10)")
	t.check(not c.key_digit(1, false), "no squads: 1 is not a chip key")
	t.check(not c.clear() and not c.has_selection(), "nothing selected")
	c.order("hold")   # nothing selected: no command
	c.queue_free()

func scene_test_chips_select_and_order(t) -> void:
	var r := AS._with_squad(SEED)
	var s = r[0]
	var sqs: Array = r[2]
	t.check(sqs.size() >= 1, "a squad was recruited (%s)" % [sqs])
	if sqs.is_empty():
		return
	var sq := int(sqs[0])
	var c = _chips(t, s)
	var changes: Array = []
	var cmds: Array = []
	var looks: Array = []
	c.changed.connect(func(ids): changes.append(Array(ids)))
	c.command.connect(func(cmd): cmds.append(cmd))
	c.look_at.connect(func(x, y): looks.append(Vector2(x, y)))
	t.check(c.has_squads() and c.root.visible, "my squad: the strip shows")
	var chip0: Button = c.root.find_child("Chip0", true, false)
	t.check(chip0 != null and chip0.visible and chip0.text.begins_with("1  Militia "), "chip 1 names the squad (%s)" % (chip0.text if chip0 else "?"))
	var hold: Button = c.root.find_child("ActHold", true, false)
	t.check(hold != null and not hold.visible, "no selection: no Hold button")
	# Number key 1 picks chip 1; a key past the last chip is not ours.
	t.check(c.key_digit(1, false), "1 is chip 1")
	t.check(c.selected == PackedInt32Array([sq]) and chip0.button_pressed, "selected, chip drawn pressed")
	t.check(changes.size() >= 1 and changes.back() == [sq], "changed emitted (%s)" % [changes])
	t.check(hold.visible, "with a selection Hold / Stop / Retreat show")
	t.check(not c.key_digit(c._ids.size() + 1, false), "a key past the last chip is not used")
	t.check(not c.key_digit(0, false) and not c.key_digit(10, false), "0 and 10 are never chips")
	# Shift toggles; set_selection keeps only my squads.
	c.pick(sq, true)
	t.check(not c.has_selection() and not hold.visible, "Shift+pick on a picked squad drops it")
	c.set_selection([sq, 9999, sq])
	t.check(c.selected == PackedInt32Array([sq]), "set_selection keeps only my squads, once (%s)" % [c.selected])
	# The three buttons: one army_order each for the selected squads, valid for the sim.
	for nm in ["Hold", "Stop", "Retreat"]:
		var b: Button = c.root.find_child("Act" + nm, true, false)
		t.check(b != null and b.visible, "%s button shown" % nm)
		if b != null:
			b.pressed.emit()
	t.check(cmds.size() == 3, "three commands (%d)" % cmds.size())
	var ops: Array = []
	for cmd in cmds:
		ops.append(cmd.op)
		t.check(cmd.type == "army_order" and cmd.squads == [sq] and int(cmd.tick) == int(s.tick), "an order for the squad (%s)" % [cmd])
		t.check(OrdersArmy.validate(cmd) == "", "the sim's own check passes (%s)" % OrdersArmy.validate(cmd))
	t.check(ops == ["hold", "stop", "retreat"], "Hold, Stop, Retreat (%s)" % [ops])
	if cmds.size() == 3:
		AS._apply_now(s, [cmds[0]])
		t.check(int(s.army.squads.op[sq]) == AD.Op.HOLD, "applied, the squad holds (op %d)" % int(s.army.squads.op[sq]))
	# Chip clicks: a click selects, a double-click looks at the squad.
	c.clear()
	var e := InputEventMouseButton.new()
	e.button_index = MOUSE_BUTTON_LEFT
	e.pressed = true
	c._chip_input(e, 0)
	t.check(c.selected == PackedInt32Array([sq]), "a click on chip 1 selects it")
	e.double_click = true
	c._chip_input(e, 0)
	t.check(looks.size() == 1, "a double-click looks at the squad (%s)" % [looks])
	if looks.size() == 1:
		var ctr: Vector2i = SquadChips.squad_centre(s.army, sq)
		var want := Vector2(ctr.x / float(Defs.SUB), ctr.y / float(Defs.SUB))
		t.check(ctr.x >= 0 and looks[0].distance_to(want) < 0.01, "at the squad's centre in tiles (%s vs %s)" % [looks[0], want])
	# F1 hides the strip at once and brings it back.
	c.shown = false
	t.check(not c.root.visible, "shown = false hides it at once")
	c.shown = true
	t.check(c.root.visible, "shown = true shows it again")
	# Esc-style clear.
	t.check(c.clear() and not c.has_selection() and not c.clear(), "clear once, then nothing to clear")
	c.queue_free()

## The strip's chips and buttons as one screen rect (the row spans its width and centres them).
func _strip(c) -> Rect2:
	var r: Rect2 = c._row.get_global_rect()
	var w: float = c._row.get_combined_minimum_size().x
	return Rect2(r.position.x + (r.size.x - w) * 0.5, r.position.y, w, r.size.y)

## The placement maths with plain controls (exact rects without a frame): the strip lifts over a bar it is told
## about, moves left of a card at the right edge that reaches into its row, and goes back once they hide.
func scene_test_chips_keep_clear_of_bars_and_the_key_card(t) -> void:
	var r := AS._with_squad(SEED)
	var s = r[0]
	if (r[2] as Array).is_empty():
		t.check(false, "no squad")
		return
	# A 1280x720 SubViewport: the suite's own root window is tiny when headless (about 64 px), too small for a strip
	# that has to clear anything (run 20261210-185438-440e8d saw it start at y 4 in a 64 px wide view).
	var sv := SubViewport.new()
	sv.size = Vector2i(1280, 720)
	t.root.add_child(sv)
	var c = SquadChips.new()
	sv.add_child(c)
	c.setup(s, 0)
	var vp: Vector2 = c._row.get_viewport().get_visible_rect().size
	t.check(vp.is_equal_approx(Vector2(1280, 720)), "the chips measure their own viewport (%s)" % [vp])
	var r0 := _strip(c)
	t.check(r0.size.x > 0.0 and r0.end.y <= vp.y and r0.position.y > vp.y * 0.5, "the strip starts at the bottom (%s)" % [r0])
	var holder := Control.new()
	sv.add_child(holder)
	var bar := Control.new()
	holder.add_child(bar)
	bar.position = Vector2(r0.position.x - 20.0, r0.position.y + 4.0)
	bar.size = Vector2(r0.size.x + 40.0, r0.size.y)
	var card := Control.new()
	holder.add_child(card)
	card.position = Vector2(r0.get_center().x, r0.position.y - 30.0)
	card.size = Vector2(vp.x - 4.0 - r0.get_center().x, r0.size.y + 60.0)
	card.visible = false
	c.above.append(bar)
	c.beside.append(card)
	c.refresh()
	var r1 := _strip(c)
	t.check(not r1.intersects(bar.get_global_rect()) and r1.end.y <= bar.get_global_rect().position.y,
		"the strip sits over the bar (%s vs %s)" % [r1, bar.get_global_rect()])
	bar.visible = false
	card.visible = true
	c.refresh()
	var r2 := _strip(c)
	t.check(not r2.intersects(card.get_global_rect()) and r2.position.x >= 0.0 and is_equal_approx(r2.end.y, r0.end.y),
		"the strip moves left of the card at its own height (%s vs %s)" % [r2, card.get_global_rect()])
	# v0.2.1 fix: a card reaching so far left that the strip no longer fits beside it: the strip sits above the card
	# (it was clamped to the room left of the card and drawn over it).
	var card_x := card.position.x
	card.position.x = r0.size.x * 0.5
	card.size.x = vp.x - 4.0 - card.position.x
	c.refresh()
	var r3 := _strip(c)
	t.check(not r3.intersects(card.get_global_rect()) and r3.end.y <= card.get_global_rect().position.y and r3.position.x >= 0.0,
		"a strip too wide to fit beside the card sits above it (%s vs %s)" % [r3, card.get_global_rect()])
	card.position.x = card_x
	card.visible = false
	c.refresh()
	t.check(_strip(c).is_equal_approx(r0), "both hidden: the strip is back (%s)" % [_strip(c)])
	t.root.remove_child(sv)
	sv.free()

func scene_test_chips_refresh_does_not_rebuild_when_nothing_changed(t) -> void:
	var r := AS._with_squad(SEED)
	var s = r[0]
	if (r[2] as Array).is_empty():
		t.check(false, "no squad")
		return
	var c = _chips(t, s)
	var chip0: Button = c.root.find_child("Chip0", true, false)
	var before: String = chip0.text
	var sig: PackedInt32Array = c._sig
	c.refresh()
	c.refresh()
	t.check(c._sig == sig and chip0.text == before, "same squads: same chips")
	c.queue_free()

## Lane fs-int (c): the menu bar's hand-name line ("Dock   (20 stone, 60 planks, 5 parts)") sits just above the bar;
## the strip keeps that line free whether the name shows or not (it covered it in play run 20261216-134849).
func scene_test_chips_keep_the_hand_name_line_free(t) -> void:
	var r := AS._with_squad(SEED)
	var s = r[0]
	if (r[2] as Array).is_empty():
		t.check(false, "no squad")
		return
	var sv := SubViewport.new()
	sv.size = Vector2i(1280, 720)
	t.root.add_child(sv)
	var col := VBoxContainer.new()
	sv.add_child(col)
	GameTheme.apply(col)
	var nl := Label.new()
	GameTheme.set_font(nl, 1)
	nl.text = "Dock   (20 stone, 60 planks, 5 parts)"
	col.add_child(nl)
	var vp := Vector2(1280, 720)
	var nh: float = nl.get_combined_minimum_size().y
	col.position = Vector2(400, vp.y - GameMenuBar.reserve_px(vp) - nh)
	col.size = Vector2(480, nh)
	var c = SquadChips.new()
	sv.add_child(c)
	c.name_line = nl
	c.setup(s, 0)
	c.refresh()
	var r0 := _strip(c)
	var nr: Rect2 = nl.get_global_rect()
	t.check(r0.size.x > 0.0 and not r0.intersects(nr) and r0.end.y <= nr.position.y, "the strip covers the hand-name line (%s vs %s)" % [r0, nr])
	nl.visible = false
	c.refresh()
	t.check(_strip(c).is_equal_approx(r0), "the strip hops when the hand name hides (%s vs %s)" % [_strip(c), r0])
	t.root.remove_child(sv)
	sv.free()
