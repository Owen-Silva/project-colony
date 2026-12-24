extends RefCounted
## Lane reach-3: the M map in a narrow window (393 and 320 wide). The ARMY list, the waypoint card and the power button
## stand under the goods bar and off each other, the key card is folded to one "Keys" button that a real click opens
## and closes, and the hint of an armed tool has one place that no card covers. From 1024 wide on nothing moves; there
## the hint that follows the pointer keeps off the key card.

const GameTheme = preload("res://ui/game_theme.gd")
const Overlays = preload("res://ui/map_overlays.gd")
const MC = preload("res://tests/test_map_click.gd")
const Left = preload("res://tests/test_ui_left.gd")

const NARROW := [Vector2i(393, 852), Vector2i(320, 568)]
const WIDE := [Vector2i(1024, 768), Vector2i(1280, 720), Vector2i(1920, 1080)]

func _frames(rig: Array) -> void:
	var m = rig[0]
	var left = Left.new()
	for i in 4:
		Left._scaled(m)
		left._settle(m, [m.map_view], true)
		m.squad_chips.refresh()
		m.squad_chips._process(0.3)
		m.map_view.update_frame(0.016)
		m.army_overlay.panel.refresh()
		Left._sort(m.map_view)
		Left._sort(m.army_overlay)

func _open(t, mc, vp: Vector2i, squads := 2) -> Array:
	var rig: Array = mc._rig(t, squads)
	rig[2].size = vp
	_frames(rig)
	return rig

## The cards of the map page on screen now: name -> rect.
func _cards(m) -> Dictionary:
	var out := {}
	for n in ["WaypointPanel", "PowerToggle", "MapKeys", "MapKeysBtn"]:
		var c = m.map_view.find_child(n, true, false)
		if c is Control and c.is_visible_in_tree():
			out[n] = c.get_global_rect()
	var p: Control = m.army_overlay.panel
	if p.is_visible_in_tree():
		out["ArmyPanel"] = p.get_global_rect()
	return out

func _meet(cards: Dictionary) -> Array:
	var out: Array = []
	var names := cards.keys()
	for i in names.size():
		for j in range(i + 1, names.size()):
			if cards[names[i]].grow(-0.5).intersects(cards[names[j]].grow(-0.5)):
				out.append("%s %s / %s %s" % [names[i], cards[names[i]], names[j], cards[names[j]]])
	return out

func scene_test_narrow_cards_under_the_goods_bar(t) -> void:
	for vp: Vector2i in NARROW:
		var mc = MC.new()
		var rig := _open(t, mc, vp)
		var m = rig[0]
		var bar: Rect2 = m.hud_colony.top_rect()
		var cards := _cards(m)
		t.check(bar.has_area() and cards.has("ArmyPanel") and cards.has("WaypointPanel") and cards.has("PowerToggle"),
			"%s: the goods bar %s and the cards are up: %s" % [vp, bar, cards])
		for n in cards:
			t.check(not cards[n].grow(-0.5).intersects(bar), "%s: %s %s is clear of the goods bar %s" % [vp, n, cards[n], bar])
			t.check(Rect2(Vector2.ZERO, Vector2(vp)).encloses(cards[n]), "%s: %s %s is on the screen" % [vp, n, cards[n]])
		t.check(_meet(cards).is_empty(), "%s: no card lies on another: %s" % [vp, _meet(cards)])
		mc._done(rig)

func scene_test_narrow_keys_button(t) -> void:
	for vp: Vector2i in NARROW:
		var mc = MC.new()
		var rig := _open(t, mc, vp)
		var m = rig[0]
		var btn: Button = m.map_view._keys_btn
		var card: Control = m.map_view._keys_panel
		t.check(btn.is_visible_in_tree() and btn.text == "Keys" and not card.is_visible_in_tree(), "%s: the key card is folded to the Keys button" % vp)
		for r: Rect2 in m.squad_chips.strip_rects() + m.hud_colony.bottom_rects() + [m.hud_colony.menu_bar_rect()]:
			t.check(not r.grow(-0.5).intersects(btn.get_global_rect()), "%s: the button %s is clear of %s" % [vp, btn.get_global_rect(), r])
		MC._click(rig, btn.get_global_rect().get_center())
		_frames(rig)
		t.check(card.is_visible_in_tree(), "%s: a click opens the card" % vp)
		var cr := card.get_global_rect()
		t.check(Rect2(Vector2.ZERO, Vector2(vp)).encloses(cr) and not cr.grow(-0.5).intersects(btn.get_global_rect())
			and not cr.grow(-0.5).intersects(m.hud_colony.top_rect()), "%s: the open card %s is on the screen, off its button and the goods bar" % [vp, cr])
		MC._click(rig, btn.get_global_rect().get_center())
		_frames(rig)
		t.check(btn.is_visible_in_tree() and not card.is_visible_in_tree(), "%s: a second click folds it" % vp)
		mc._done(rig)

func scene_test_narrow_hint_has_one_place(t) -> void:
	for vp: Vector2i in NARROW:
		var mc = MC.new()
		var rig := _open(t, mc, vp)
		var m = rig[0]
		m.squad_chips.selected = PackedInt32Array(MC._mine(rig))
		_frames(rig)
		var ov = m.army_overlay
		var spots := {}
		for at in [Vector2(30, 200), Vector2(vp) * 0.5, Vector2(vp) - Vector2(8, 8)]:
			ov._mouse = at
			spots[ov.label_layout("Shell", "Click the spot the guns shell. Right click or Esc: stop.").rect] = true
		t.check(spots.size() == 1, "%s: the hint stands in one place wherever the pointer is: %s" % [vp, spots.keys()])
		var hr: Rect2 = spots.keys()[0]
		var over: Array = m.squad_chips.strip_rects() + m.hud_colony.bottom_rects() + [m.hud_colony.menu_bar_rect(), m.hud_colony.top_rect()]
		over.append_array(_cards(m).values())
		t.check(not m.squad_chips.strip_rects().is_empty(), "%s: the squad buttons are up" % vp)
		t.check(Rect2(Vector2.ZERO, Vector2(vp)).encloses(hr), "%s: the hint %s is on the screen" % [vp, hr])
		for r: Rect2 in over:
			t.check(not r.has_area() or not r.grow(-0.5).intersects(hr), "%s: the hint %s is clear of %s" % [vp, hr, r])
		mc._done(rig)

## A16: a phone on its side: the ARMY list's frame lay under the end of the goods bar.
func scene_test_a16_flat_phone_list_is_clear_of_the_bar(t) -> void:
	for vp: Vector2i in [Vector2i(568, 320), Vector2i(852, 393)]:
		var mc = MC.new()
		var rig := _open(t, mc, vp)
		var list: Rect2 = _cards(rig[0]).get("ArmyPanel", Rect2())
		var bar: Rect2 = rig[0].hud_colony.top_rect()
		t.check(list.has_area() and not list.grow(-0.5).intersects(bar), "%s: the ARMY list %s is clear of the goods bar %s" % [vp, list, bar])
		t.check(Rect2(Vector2.ZERO, Vector2(vp)).encloses(list), "%s: the ARMY list %s is on the screen" % [vp, list])
		mc._done(rig)

## A15: wherever the pointer is, the armed tool's hint lies whole on the screen and on no card, bar or button.
func scene_test_a15_hint_lies_on_no_card(t) -> void:
	for vp: Vector2i in NARROW + [Vector2i(568, 320)] + WIDE:
		for open: bool in [false, true]:
			var mc = MC.new()
			var rig := _open(t, mc, vp, 3)    # three rows: the ARMY list reaches lower (pictures 4)
			var m = rig[0]
			var keys: Button = m.map_view._keys_btn
			if open:
				if not keys.is_visible_in_tree():
					mc._done(rig)
					continue        # a wide window always shows the card
				MC._click(rig, keys.get_global_rect().get_center())
			m.squad_chips.selected = PackedInt32Array(MC._mine(rig))
			Left._fill(m.sim.colony)    # the STORAGE FULL strip takes room too
			for i in 3:
				_frames(rig)
				var goals = m.get_node_or_null(^"GoalCards")
				if goals != null:
					goals.refresh()
					goals._place()
			var ov = m.army_overlay
			var over := _cards(m)
			over["goods bar"] = m.hud_colony.top_rect()
			over["goal cards"] = m.hud._goal_cards_rect()
			over["clock"] = m.hud._clock_card_rect()
			over["banner"] = m.hud_survival.banner_rect()
			for r: Rect2 in m.squad_chips.strip_rects():
				over["squad %d" % over.size()] = r
			print("SAY a15 %s keys %s: %s" % [vp, open, over])
			t.check(not m.squad_chips.strip_rects().is_empty(), "%s: the squad buttons are up" % vp)
			t.check(over["banner"].has_area(), "%s: the STORAGE FULL strip is up" % vp)
			var bad := []
			var tried := 0
			for x in 9:
				for y in 9:
					ov._mouse = Vector2(vp) * Vector2(x + 0.5, y + 0.5) / 9.0
					var hr: Rect2 = ov.label_layout("Patrol  (3 squads)", "Click points, right-click to start the loop. Shift = queue. Esc stops.").rect
					tried += 1
					if not Rect2(Vector2.ZERO, Vector2(vp)).encloses(hr):
						bad.append("%s off screen %s" % [ov._mouse, hr])
					for n in over:
						if over[n].has_area() and over[n].grow(-0.5).intersects(hr):
							bad.append("%s: %s on %s %s" % [ov._mouse, hr, n, over[n]])
			t.check(bad.is_empty(), "%s keys %s: the hint is covered %d times in %d: %s" % [vp, open, bad.size(), tried, bad.slice(0, 3)])
			mc._done(rig)

## A15: the same on a flat phone in a town as a player has it (the picture that showed the fault): "Your first steps",
## the Approval line, STORAGE FULL and Hold / Stop / Retreat leave the hint less room than the bare test town above.
func scene_test_a15_hint_on_a_full_flat_phone(t) -> void:
	var vp := Vector2i(568, 320)
	var keep: int = GameTheme.ui_scale
	var left = Left.new()
	var m = left._main_at(t, vp)
	left._squads(t, m)
	left._fill(m.sim.colony)
	m.open_map()
	m.map_view.center_on(m.sim.colony.home.x, m.sim.colony.home.y)
	m.squad_chips.set_selection(Array(m.squad_chips._ids))
	# The game makes the goal cards at its first alert poll, which a test never reaches: put up here, where they stood.
	var goals = load("res://ui/goal_cards.gd").attach(m)
	goals.auto_refresh = false
	goals.placed = Rect2(6, 144, 171, 97)
	for i in 3:
		_frames([m])
	var over := _cards(m)
	over["goods bar"] = m.hud_colony.top_rect()
	over["goal cards"] = m.hud._goal_cards_rect()
	over["clock"] = m.hud._clock_card_rect()
	over["banner"] = m.hud_survival.banner_rect()
	for n in ["ArmyPanel", "MapKeys", "goal cards", "banner"]:
		t.check(over.has(n) and over[n].has_area(), "%s is up: %s" % [n, over.get(n)])
	t.check(m.squad_chips.strip_rects().size() > 3, "Hold, Stop and Retreat are up: %s" % [m.squad_chips.strip_rects()])
	for r: Rect2 in m.squad_chips.strip_rects():
		over["squad %d" % over.size()] = r
	print("SAY a15 full %s: %s" % [vp, over])
	var ov = m.army_overlay
	var at: Array[Vector2] = [Vector2(350, 115)]    # the pointer in that picture: just off the key card's corner
	for x in range(10, vp.x, 20):
		for y in range(10, vp.y, 20):
			at.append(Vector2(x, y))
	var bad := []
	var tight := 0        # places where only the shortest lines find room: none = this town proves nothing
	for p in at:
		ov._mouse = p
		var b: Dictionary = ov.label_layout("Patrol  (3 squads)", "Click points; right-click to start the loop. Shift = queue. Esc stops.")
		if not [1.0, 0.6, 0.42].any(func(share: float) -> bool: return ov._off_cards(ov._label_try("Patrol  (3 squads)",
				"Click points; right-click to start the loop. Shift = queue. Esc stops.", share).rect)):
			tight += 1
		if not Rect2(Vector2.ZERO, Vector2(vp)).encloses(b.rect):
			bad.append("%s off screen %s" % [p, b.rect])
		for n in over:
			if over[n].has_area() and over[n].grow(-0.5).intersects(b.rect):
				bad.append("%s: %s on %s %s" % [p, b.rect, n, over[n]])
	print("SAY a15 full %s: %d places, %d need the shortest lines, %d bad; cards %s" % [vp, at.size(), tight, bad.size(), ov.map_cards()])
	t.check(tight > 0, "the town is as full as in the picture: some place needs the shortest lines")
	t.check(bad.is_empty(), "%s full town: the hint is covered %d times in %d: %s" % [vp, bad.size(), at.size(), bad.slice(0, 4)])
	m.get_parent().queue_free()
	GameTheme.ui_scale = keep

func scene_test_wide_only_the_hint_moves(t) -> void:
	for vp: Vector2i in WIDE:
		var mc = MC.new()
		var rig := _open(t, mc, vp)
		var m = rig[0]
		var k := float(GameTheme.ui_scale)
		var cards := _cards(m)
		t.check(not cards.has("MapKeysBtn") and cards.has("MapKeys"), "%s: the whole key card, no Keys button: %s" % [vp, cards.keys()])
		# A16: at 1024 the goods bar reaches the ARMY list's column and hid its title, so there it stands under the bar
		var bar: Rect2 = m.hud_colony.top_rect()
		var list: Rect2 = cards.get("ArmyPanel", Rect2())
		var want_y := bar.end.y + 4.0 * k if vp.x == 1024 else 26.0 * k
		t.check(list.position.y == want_y, "%s: the ARMY list's top is %s, wanted %s" % [vp, list, want_y])
		t.check(list.has_area() and not list.grow(-0.5).intersects(bar), "%s: the ARMY list %s is clear of the goods bar %s" % [vp, list, bar])
		var card: Rect2 = cards.get("MapKeys", Rect2())
		var ov = m.army_overlay
		t.check(not ov.hint_fixed(), "%s: the hint follows the pointer" % vp)
		for at in [card.position + Vector2(-20, 10), card.position + Vector2(10, -20), card.get_center(), card.end - Vector2(4, 4)]:
			ov._mouse = at
			var hr: Rect2 = ov.label_layout("Shell", "Click the spot the guns shell. Right click or Esc: stop.").rect
			t.check(not hr.intersects(card) and Rect2(Vector2.ZERO, Vector2(vp)).encloses(hr), "%s: pointer %s, hint %s, key card %s" % [vp, at, hr, card])
		ov._mouse = Vector2(vp) * 0.5
		var free: Rect2 = ov.label_layout("Shell", "").rect
		t.check(free.position.x == vp.x * 0.5 + 10.0 * k, "%s: away from the card it stays at the pointer (%s)" % [vp, free])
		mc._done(rig)

static func _eq(t, got, want, what: String) -> void:
	t.check(got == want, "%s: %s, wanted %s" % [what, got, want])

func test_hint_places(t) -> void:
	var vp := Vector2(320, 568)
	_eq(t, Overlays.hint_spot(vp, 30, 6, []), Rect2(6, 532, 308, 30), "nothing in the way: the bottom")
	_eq(t, Overlays.hint_spot(vp, 30, 6, [Rect2(0, 540, 320, 28)]), Rect2(6, 507, 308, 30), "above a bar")
	_eq(t, Overlays.hint_spot(vp, 30, 6, [Rect2(100, 490, 40, 20), Rect2(0, 540, 320, 28)]), Rect2(6, 457, 308, 30), "above both, in any order")
	_eq(t, Overlays.hint_spot(vp, 30, 6, [Rect2()]), Rect2(6, 532, 308, 30), "an empty rect does not count")
	var card := Rect2(800, 500, 200, 200)
	var none: Array[Rect2] = []
	_eq(t, Overlays.label_off_card(Vector2(100, 100), 50, 10, 20, card, none, 2), Vector2(100, 100), "clear of the card: stays")
	_eq(t, Overlays.label_off_card(Vector2(790, 600), 50, 10, 20, card, none, 2), Vector2(748, 600), "at its left edge: left")
	_eq(t, Overlays.label_off_card(Vector2(900, 505), 50, 10, 20, card, none, 2), Vector2(900, 488), "at its top edge: up")
	var name_there: Array[Rect2] = [Rect2(880, 470, 60, 20)]
	_eq(t, Overlays.label_off_card(Vector2(900, 505), 50, 10, 20, card, name_there, 2), Vector2(748, 505), "a waypoint name above: left")
