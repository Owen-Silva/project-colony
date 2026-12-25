extends RefCounted
## Lane s3b-hud: stage 3 wired into the playing game through main.gd + the colony HUD. Real input path
## (synthetic events + mouse_override, like test_controls): R tech tree (modal, Esc), a tech card click
## reaching the sim, the building panel's automation controls landing in the sim, P on the map = power
## overlay, every stage 3 kind through hand + ghost + panel, the road tool (lay by right drag, remove
## by left), and the HUD draw cache staying idle with the panel open.

const Defs = preload("res://sim/defs.gd")
const Commands = preload("res://sim/commands.gd")
const Contract = preload("res://ui/contract.gd")
const Industry = preload("res://sim/industry.gd")
const ColonyHud = preload("res://ui/colony_hud.gd")

# --- helpers ---------------------------------------------------------------------------

static func _key(k: Key, pressed := true) -> InputEventKey:
	var e := InputEventKey.new()
	e.physical_keycode = k
	e.keycode = k
	e.pressed = pressed
	return e

static func _mouse(button: MouseButton, pressed: bool, at := Vector2.ZERO) -> InputEventMouseButton:
	var e := InputEventMouseButton.new()
	e.button_index = button
	e.pressed = pressed
	e.position = at
	return e

## Press and release a key through the path real input takes.
func _tap(m, k: Key) -> void:
	m._input(_key(k))
	m._unhandled_input(_key(k))
	m._input(_key(k, false))

func _queued(m, type: String) -> Array:
	var out: Array = []
	for c in m.sim._queue:
		if c.get("type") == type:
			out.append(c)
	return out

## Lands queued commands (one tick = 33 ms) without the HUD timer mattering.
func _ticks(m, n := 3) -> void:
	for i in n:
		m._process(0.05)

func _cheat(m, name: String, args: Array) -> void:
	m.sim.enqueue(Commands.cheat(m.sim.tick, name, args))
	_ticks(m, 1)

## A free spot (valid placement for `kind`) 2..5 tiles from the hero, or (-1, -1).
func _spot(s, kind: String) -> Vector2i:
	var h: Vector2i = s.hero_tile()
	for r in range(2, 6):
		for dy in range(-r, r + 1):
			for dx in range(-r, r + 1):
				var x := posmod(h.x + dx, Defs.WORLD_W)
				if s.placement_error(kind, x, h.y + dy) == "":
					return Vector2i(x, h.y + dy)
	return Vector2i(-1, -1)

## A finished building of `kind` added straight into the colony (UI tests; no placement rules).
func _building(s, kind: String, x: int, y: int) -> Dictionary:
	var b: Dictionary = s.colony._new_building(kind, x, y)
	b.done = true
	s.colony._add_building(b)
	return b

func _hand(m) -> void:
	m.set_hand("")

# --- tech screen ------------------------------------------------------------------------

func scene_test_s3b_r_toggles_tech_screen_modal(t) -> void:
	var m = t._new_main()
	_hand(m)
	t.check(m.tech_screen != null and not m.tech_screen.is_open(), "tech screen exists, closed at start")
	_tap(m, KEY_R)
	t.check(m.tech_screen.is_open(), "R did not open the tech screen")
	t.check(m._modal(), "the tech screen is not modal")
	m._input(_key(KEY_D))                         # WASD blocked while it is open
	m._process(0.016)
	t.check(m._sent_move == Vector2i.ZERO, "D moved the hero with the tech screen open (%s)" % m._sent_move)
	m._input(_key(KEY_D, false))
	_tap(m, KEY_E)                                # other screens' keys do nothing
	t.check(not m.inventory.is_open(), "E opened the inventory over the tech screen")
	t.check(m.tech_screen.is_open(), "E closed the tech screen")
	_tap(m, KEY_R)
	t.check(not m.tech_screen.is_open(), "R did not close the tech screen")
	t.check(not m._modal(), "still modal after closing")
	_tap(m, KEY_R)
	m._unhandled_input(_key(KEY_ESCAPE))
	t.check(not m.tech_screen.is_open(), "Esc did not close the tech screen")
	t.check(not m.hud.menu_open(), "Esc opened the pause menu instead of only closing the tech screen")
	t.check(not m.sim.paused and _queued(m, "pause").is_empty(), "the tech screen paused the sim (the inventory doesn't)")
	_tap(m, KEY_R)
	m.start_new_game(77, Defs.Difficulty.CHILL)
	t.check(not m.tech_screen.is_open(), "a new game left the tech screen open")
	m.queue_free()

func scene_test_s3b_tech_click_reaches_sim(t) -> void:
	var m = t._new_main()
	_tap(m, KEY_R)
	var card: Button = m.tech_screen.cards.get("mining")
	t.check(card != null, "no Mining card")
	if card == null:
		m.queue_free()
		return
	card.pressed.emit()                           # the card's own click handler
	var q := _queued(m, "research_set")
	t.check(q.size() == 1 and String(q[0].get("node")) == "mining", "card click did not enqueue research_set mining: %s" % [q])
	_ticks(m)
	t.check(m.sim.colony.tech.current == "mining", "research_set did not reach the sim (current '%s')" % m.sim.colony.tech.current)
	m.queue_free()

# --- building panel: automation ------------------------------------------------------------

func scene_test_s3b_panel_automation_reaches_sim(t) -> void:
	var m = t._new_main()
	_hand(m)
	_cheat(m, "unlock_tech", ["all"])
	var p := _spot(m.sim, "smelter")
	t.check(p.x >= 0, "no smelter spot near the hero")
	if p.x < 0:
		m.queue_free()
		return
	var id: int = m.sim.colony.place("smelter", p.x, p.y)
	m.sim.colony.debug_complete(id)
	m._process(0.016)
	m.mouse_override = m.tile_to_screen(p)
	m._unhandled_input(_mouse(MOUSE_BUTTON_RIGHT, true, m.mouse_override))   # right click = its panel
	m._input(_mouse(MOUSE_BUTTON_RIGHT, false, m.mouse_override))
	var hc = m.hud_colony
	t.check(m.selected_id == id and hc.panel.visible, "right click did not open the smelter's panel")
	t.check(hc.auto != null and hc.auto.visible and hc.auto.building_id == id, "automation panel not shown for the smelter")
	hc.auto.plus.target.pressed.emit()
	hc.auto.prio_btns[2].pressed.emit()
	hc.auto.assign_btn.pressed.emit()
	t.check(_queued(m, "set_target").size() == 1 and _queued(m, "set_priority").size() == 1 and _queued(m, "auto_assign").size() == 1,
		"panel controls did not reach main's queue: %s" % [m.sim._queue])
	_ticks(m)
	var b = m.sim.colony.building(id)
	t.check(int(b.get("target", 0)) == hc.auto.TARGET_STEP, "target not set in the sim: %s" % b.get("target"))
	t.check(int(b.get("prio", 1)) == 2, "priority not set in the sim: %s" % b.get("prio"))
	t.check(m.sim.colony.auto_assign, "auto-assign not on in the sim")
	m._process(0.3)                               # HUD refresh: the panel keeps showing it
	t.check(hc.auto.values.target.text == str(hc.auto.TARGET_STEP), "panel target text '%s'" % hc.auto.values.target.text)
	m.queue_free()

# --- P on the map ---------------------------------------------------------------------------

func scene_test_s3b_p_power_overlay_on_map(t) -> void:
	var m = t._new_main()
	_tap(m, KEY_P)
	_ticks(m, 1)
	t.check(m.sim.paused, "P without the map did not pause")
	_tap(m, KEY_P)
	_ticks(m, 1)
	t.check(not m.sim.paused, "P did not unpause")
	_tap(m, KEY_M)
	t.check(m.map_view.visible, "M did not open the map")
	var was: bool = m.map_view.power_overlay
	_tap(m, KEY_P)
	_ticks(m, 1)
	t.check(m.map_view.power_overlay == not was, "P on the map did not toggle the power overlay")
	t.check(not m.sim.paused and _queued(m, "pause").is_empty(), "P on the map paused the game")
	_tap(m, KEY_P)
	t.check(m.map_view.power_overlay == was, "second P did not toggle the overlay back")
	_tap(m, KEY_M)
	m.queue_free()

# --- every stage 3 kind ------------------------------------------------------------------------

func scene_test_s3b_every_s3_kind_hotbar_ghost_panel(t) -> void:
	var m = t._new_main()
	var s = m.sim
	var h: Vector2i = s.hero_tile()
	m._process(0.016)                             # places the camera (tile_to_screen needs it)
	# locked first: the ghost is red with the sim's reason
	m.begin_build("smelter")
	t.check(m.build_kind == "smelter", "smelter not holdable while locked")
	m.hud_colony.refresh(s, 0)
	m.swap_hand()                                 # lane qol: the one off-hand slot shows it (then back in hand)
	m.hud_colony.refresh(s, 0)
	t.check(m.recent == ["smelter"] and m.menu_bar._recent_icons[0].modulate.a < 1.0, "locked smelter off-hand icon not dimmed")
	m.swap_hand()
	m.mouse_override = m.tile_to_screen(Vector2i(posmod(h.x + 3, Defs.WORLD_W), h.y))
	m._process(0.016)
	var why: String = s.placement_error("smelter", m.ghost_tile.x, m.ghost_tile.y)
	t.check(not m.ghost_ok and why.contains("research"), "locked smelter ghost: ok=%s, reason '%s'" % [m.ghost_ok, why])
	t.check(m.hud_colony._tip_box.visible and m.hud_colony.tip.text.replace("\n", " ").contains(why), "tip lacks the reason: '%s'" % m.hud_colony.tip.text)
	_cheat(m, "unlock_tech", ["all"])
	for r in [Defs.Res.LOGS, Defs.Res.STONE, Defs.Res.PLANKS, Defs.Res.CUT_STONE, Defs.Res.IRON, Defs.Res.COAL]:
		s.colony.stock[r] = 60
	m.hud_colony.refresh(s, 0)
	m.swap_hand()
	m.hud_colony.refresh(s, 0)
	t.check(m.recent == ["smelter"] and m.menu_bar._recent_icons[0].modulate.a == 1.0, "unlocked smelter off-hand icon still dimmed")
	m.swap_hand()
	var i := 0
	for kind: String in Defs.BUILD_ORDER_S3:
		m.begin_build(kind)
		t.check(m.build_kind == kind, "%s: begin_build did not hold it" % kind)
		t.check(ColonyHud.icon(kind) != null, "%s: no building icon" % kind)
		m._process(0.016)
		t.check(m.colony_view.ghost_kind == kind or m.colony_view.ghost_kind == "", "%s: ghost kind '%s'" % [kind, m.colony_view.ghost_kind])
		if m.colony_view.ghost_kind == kind:
			t.check(m.hud_colony.tip.text.begins_with(Defs.bdef(kind).name), "%s: tip '%s'" % [kind, m.hud_colony.tip.text])
		# a finished one off to the side, opened in the panel with some stage 3 state on it
		var b := _building(s, kind, posmod(h.x - 30 + i * 4, Defs.WORLD_W), h.y + 12)
		i += 1
		b["wear"] = 50
		b["fuel"] = 30
		m.select_building(b.id)
		m._process(0.3)                           # HUD refresh with the panel open
		t.check(m.hud_colony.panel.visible and m.hud_colony._title.text != "", "%s: panel not shown" % kind)
		var lines: Array = ColonyHud.building_lines(s, b)
		if Defs.bdef(kind).get("wears", false):
			t.check(lines.has("Wear 50 %  (a hauler brings 1 part)"), "%s: no wear line in %s" % [kind, lines])
		if kind == "coal_generator":
			t.check(lines.any(func(l): return String(l).begins_with("Fuel 30 s")), "generator: no fuel line in %s" % [lines])
		if kind == "wind_turbine":
			t.check(lines.any(func(l): return String(l).contains("Wind ")), "turbine: no wind line in %s" % [lines])
		if kind == "machine_shop":
			t.check(lines.any(func(l): return String(l).contains("power")), "machine shop: no power line in %s" % [lines])
		if kind == "research_hut":
			t.check(lines.any(func(l): return String(l).begins_with("Research: ")), "research hut: no project line in %s" % [lines])
		b["fire"] = 12
		t.check(String(ColonyHud.building_lines(s, b)[0]).begins_with("ON FIRE"), "%s: no fire line" % kind)
		b["fire"] = 0
		m.deselect()
	# a mine on a deposit shows its ore and what is left
	var dep := _deposit_near(s)
	if dep.is_empty():
		t.check(true, "")
		print("  note: no deposit near seed %d (mine ore line not checked)" % s.seed)
	else:
		var mb := _building(s, "mine", dep.cx, dep.cy)
		mb["ore"] = Defs.DEPOSIT_RES[dep.kind]
		mb["dep"] = dep.id
		var ml: Array = ColonyHud.building_lines(s, mb)
		t.check(ml.any(func(l): return String(l).begins_with("Digs ") and String(l).contains("left in the deposit")), "mine: no ore line in %s" % [ml])
	m.queue_free()

func _deposit_near(s) -> Dictionary:
	var h: Vector2i = s.colony.home
	var all: Array = s.world.deposits_in_rect(h.x - 48, h.y - 48, 96, 96)
	return all[0] if not all.is_empty() else {}

# --- road tool --------------------------------------------------------------------------------

## Fixed world for the road tool test (lane hudfix2): _new_main() lands on a random seed, and the old pick
## (passable + unblocked only) sometimes chose a tree / bush / boulder tile, where road_error says "clear the
## tree first": the test flaked. ROAD_SEED is checked to give two clear tiles (tests/test_hudfix2.gd too).
const ROAD_SEED := 77

## True if the road tool can pave tile p with the rule unlocked and stone in stock: the same ground rule as
## main.road_error (passable, nothing standing on it, not blocked, not a road yet, inside the colony radius).
static func _road_clear(s, p: Vector2i) -> bool:
	return Industry.road_ground(s.world, p.x, p.y) and not s.world.blocked.has(Defs.tkey(p.x, p.y)) 		and not s.colony.is_road(p.x, p.y) and Defs.tile_dist(p, s.colony.home) <= Defs.COLONY_RADIUS

## Two neighbouring clear road tiles (_road_clear) 2..4 from the hero (same row), or [].
static func _road_tiles(s) -> Array:
	var h: Vector2i = s.hero_tile()
	for dy in [2, -2, 3, -3]:
		for dx in range(-3, 3):
			var a := Vector2i(posmod(h.x + dx, Defs.WORLD_W), h.y + dy)
			var b := Vector2i(posmod(h.x + dx + 1, Defs.WORLD_W), h.y + dy)
			if _road_clear(s, a) and _road_clear(s, b):
				return [a, b]
	return []

func scene_test_s3b_road_tool_lays_and_removes(t) -> void:
	var m = t._new_main()
	m.start_new_game(ROAD_SEED, Defs.Difficulty.CHILL)   # fixed world: the same two tiles every run
	var s = m.sim
	m.set_hand(Contract.ROAD)
	t.check(m.build_kind == Contract.ROAD, "road not holdable")
	var tiles := _road_tiles(s)
	t.check(not tiles.is_empty(), "no road tiles near the hero")
	if tiles.is_empty():
		m.queue_free()
		return
	var a: Vector2i = tiles[0]
	var b: Vector2i = tiles[1]
	m._process(0.016)                             # places the camera (tile_to_screen needs it)
	m.mouse_override = m.tile_to_screen(a)
	m._process(0.016)
	t.check(m._road_ghost != null and m._road_ghost.visible and not m.ghost_ok, "locked road: ghost not shown red")
	t.check(m.hud_colony.tip.text.contains("Research"), "locked road tip: '%s'" % m.hud_colony.tip.text)
	_cheat(m, "unlock_tech", ["all"])
	s.colony.stock[Defs.Res.STONE] = 10
	m._process(0.016)
	t.check(m.ghost_ok and m.ghost_tile == a, "road ghost not ok at %s (tile %s, err '%s')" % [a, m.ghost_tile, m.road_error(a)])
	var stone: int = s.colony.stock[Defs.Res.STONE]
	# left press paves the tile (simp-a: left places), dragging onto the next one while held paves that too
	m._unhandled_input(_mouse(MOUSE_BUTTON_LEFT, true, m.mouse_override))
	var q := _queued(m, "road")
	t.check(q.size() == 1 and Vector2i(int(q[0].x), int(q[0].y)) == a, "left press: expected 1 road command at %s, got %s" % [a, q])
	m.mouse_override = m.tile_to_screen(b)
	m._process(0.016)                             # (may land the first command: it leaves the queue)
	q = _queued(m, "road")
	t.check(q.size() >= 1 and Vector2i(int(q[-1].x), int(q[-1].y)) == b, "drag onto %s: no road command there, got %s" % [b, q])
	m._input(_mouse(MOUSE_BUTTON_LEFT, false, m.mouse_override))
	_ticks(m)
	t.check(s.colony.is_road(a.x, a.y) and s.colony.is_road(b.x, b.y), "roads not laid at %s %s" % [a, b])
	t.check(int(s.colony.stock[Defs.Res.STONE]) == stone - 2 * Defs.ROAD_COST, "stone %d -> %d" % [stone, s.colony.stock[Defs.Res.STONE]])
	m._process(0.016)
	t.check(not m.ghost_ok and m.hud_colony.tip.text.replace("\n", " ").contains("already a road"), "ghost over a road: '%s'" % m.hud_colony.tip.text)
	# right press on a road with the road item selected takes it up (refund), no swing, the hand stays
	m._unhandled_input(_mouse(MOUSE_BUTTON_RIGHT, true, m.mouse_override))
	t.check(_queued(m, "road_remove").size() == 1 and m._left_mode == "" and m.build_kind == Contract.ROAD,
		"right on a road: %s, mode '%s', hand '%s'" % [_queued(m, "road_remove"), m._left_mode, m.build_kind])
	m._input(_mouse(MOUSE_BUTTON_RIGHT, false, m.mouse_override))
	_ticks(m)
	t.check(not s.colony.is_road(b.x, b.y) and s.colony.is_road(a.x, a.y), "road_remove did not take up only %s" % b)
	t.check(int(s.colony.stock[Defs.Res.STONE]) == stone - Defs.ROAD_COST, "no refund: stone %d" % s.colony.stock[Defs.Res.STONE])
	m.queue_free()

# --- HUD draw cache with the building panel open ------------------------------------------------

func _frames(m, n: int, dt := 0.016) -> void:
	for i in n:
		m._process(dt)
		m.hud_colony._process(dt)

func scene_test_s3b_cache_idle_with_panel_open(t) -> void:
	var m = t._new_main()
	_hand(m)
	_cheat(m, "unlock_tech", ["all"])
	var s = m.sim
	var h: Vector2i = s.hero_tile()
	var b := _building(s, "smelter", posmod(h.x + 20, Defs.WORLD_W), h.y + 20)
	m.select_building(b.id)
	s.paused = true                               # nothing in the sim changes
	var hc = m.hud_colony
	_frames(m, 4)
	hc.menu_bar._name_t = 0.0                     # the hand-name fade lives in the menu bar now
	_frames(m, 40, 0.05)                          # the item-name fade finishes; panel refreshes run
	t.check(hc.panel.visible and hc.auto.visible, "panel + automation not open")
	var before: int = hc.cache_renders
	_frames(m, 120)                               # ~2 s: 8 HUD refreshes of the open panel
	t.check(hc.cache_renders == before, "cache re-rendered %d times with the panel open and nothing changing" % (hc.cache_renders - before))
	s.colony.stock[Defs.Res.COAL] = 5             # first coal: its chip appears
	_frames(m, 30)
	t.check(hc.cache_renders > before, "first coal did not re-render the cache")
	t.check(hc._res_chips[Defs.Res.COAL].visible and hc._res_counts[Defs.Res.COAL].text == "5", "coal chip not shown with 5")
	before = hc.cache_renders
	_frames(m, 60)
	t.check(hc.cache_renders == before, "cache kept re-rendering after the coal chip settled (%d)" % (hc.cache_renders - before))
	s.colony.stock[Defs.Res.COAL] = 6             # a plain count change: one re-render burst, then idle
	_frames(m, 30)
	t.check(hc._res_counts[Defs.Res.COAL].text == "6", "coal count not refreshed")
	t.check(hc.cache_renders == before, "a text change re-rendered before its label redrew")
	# Same width, no relayout: the label's own redraw (end of frame, after this synchronous test) is the
	# only signal. Emit it the way the engine does, then the cache must re-render once (2 frames) and stop.
	hc._res_counts[Defs.Res.COAL].draw.emit()
	_frames(m, 30)
	var d: int = hc.cache_renders - before
	t.check(d >= 1 and d <= 2, "coal 5 -> 6 re-rendered the cache %d times (want 1..2: one change)" % d)
	before = hc.cache_renders
	_frames(m, 60)
	t.check(hc.cache_renders == before, "cache re-rendering after the coal change (%d)" % (hc.cache_renders - before))
	m.queue_free()

# --- the speed/zoom badge under the full screens ------------------------------------------

## The HUD badge ("Speed 1x  Zoom 2x", layer 10) drew over the inventory / storage / overview / tech screen
## (layer 8). It hides while any of them is open, comes back on close, stays hidden under F1, and its
## visibility does not change per frame while a screen stays open.
func scene_test_s3b_badge_hides_under_screens(t) -> void:
	var m = t._new_main()
	_hand(m)
	var badge: Label = m.hud.status_label
	m._process(0.016)
	t.check(badge.visible, "badge hidden at start")
	var crate := 0
	for b in m.sim.colony.buildings:
		if String(b.kind) == "crate":
			crate = int(b.id)
	var flips := [0]
	badge.visibility_changed.connect(func(): flips[0] += 1)
	var screens := [["inventory (E)", func(): _tap(m, KEY_E), func(): _tap(m, KEY_E), m.inventory],
		["tech (R)", func(): _tap(m, KEY_R), func(): _tap(m, KEY_R), m.tech_screen],
		["overview (Tab)", func(): _tap(m, KEY_TAB), func(): _tap(m, KEY_TAB), m.overview],
		["storage", func(): m.open_storage(crate), func(): m.escape(), m.storage_screen]]
	for sc in screens:
		(sc[1] as Callable).call()
		t.check(sc[3].is_open(), "%s did not open" % sc[0])
		t.check(not badge.visible, "badge still drawn over the %s" % sc[0])
		var f0: int = flips[0]
		for i in 20:
			m._process(0.016)
		t.check(flips[0] == f0 and not badge.visible, "badge visibility changed per frame under the %s (%d)" % [sc[0], flips[0] - f0])
		(sc[2] as Callable).call()
		t.check(not sc[3].is_open(), "%s did not close" % sc[0])
		m._process(0.016)
		t.check(badge.visible, "badge not back after closing the %s" % sc[0])
	_tap(m, KEY_F1)
	m._process(0.016)
	t.check(not badge.visible, "F1 did not hide the badge")
	_tap(m, KEY_R)
	_tap(m, KEY_R)
	m._process(0.016)
	t.check(not badge.visible, "closing a screen showed the badge while F1 hides the HUD")
	_tap(m, KEY_F1)
	m._process(0.016)
	t.check(badge.visible, "badge not back after F1")
	m.queue_free()

# --- building panel placement --------------------------------------------------------------

## Every container under `n` lays out now (a synchronous test gets no frame for the deferred sorts).
static func _sort(n: Node) -> void:
	if n is Container:
		n.notification(Container.NOTIFICATION_SORT_CHILDREN)
	for c in n.get_children():
		_sort(c)

## Sorts, re-shapes the panel's wrapping labels (in a game the frame's draw does it) and places the panel.
static func _settle(hc) -> void:
	for i in 3:
		_sort(hc.root)
		for l: Label in hc.panel.find_children("*", "Label", true, false):
			l.get_minimum_size()
		hc._place_panel()

## The tallest stage 3 panel (a machine shop with its automation, on a power network, on fire, worn) stood over
## the resource bar's second row, and the speed/toast badge drew inside it. At 1280x720, 1366x768 and 1920x1080
## the panel now clears the resource bar, the bottom cluster (hotbar + pack box + health bar) and the minimap
## (hidden while the panel is open; N still shows it, the panel then sits under it), and the badge (with a toast)
## sits outside the panel.
func scene_test_s3b_panel_clear_of_hud(t) -> void:
	var keep: int = ColonyHud.GameTheme.ui_scale
	var limited := 0                                   # sizes where the unpowered shop's details had to scroll
	for vp: Vector2i in [Vector2i(1280, 720), Vector2i(1366, 768), Vector2i(1920, 1080)]:
		var sv := SubViewport.new()
		sv.size = vp
		t.root.add_child(sv)
		var m = load("res://game/main.gd").new()
		m.show_title = false
		m.save_dir = t.tmp_dir + "test_saves/"
		sv.add_child(m)
		m.quick_path = t.tmp_dir + "test_quick.json"
		for sc in m.find_children("ThemeScaler", "", true, false):
			sc._check()                               # the ui scale follows this viewport now, not a frame later
		var k: int = ColonyHud.GameTheme.ui_scale
		t.check(k == ColonyHud.GameTheme.scale_for(Vector2(vp)), "%s: ui scale %d" % [vp, k])
		_hand(m)
		var s = m.sim
		var c = s.colony
		c.tech.unlock_all()
		for r in Defs.RES_COUNT:
			c.stock[r] = 40                           # every good known: the resource bar's two chip rows
		var h: Vector2i = s.hero_tile()
		var shop := 0
		for dd in range(4, 240):
			if shop != 0:
				break
			var bx := posmod(h.x + dd % 60, Defs.WORLD_W)
			var by: int = h.y + [-8, 8, -16, 16][dd / 60]
			if c.placement_error("coal_generator", bx, by) == "" and c.placement_error("power_pole", bx + 3, by + 2) == "" \
					and c.placement_error("machine_shop", bx + 5, by) == "":
				for e in [["coal_generator", 0, 0], ["power_pole", 3, 2], ["machine_shop", 5, 0]]:
					var id: int = c.place(e[0], bx + e[1], by + e[2])
					c.debug_complete(id)
					shop = id
		if shop == 0:
			shop = _building(s, "machine_shop", posmod(h.x + 20, Defs.WORLD_W), h.y + 20).id
			print("  note: no room for a powered block at %s (loose machine shop)" % vp)
		limited += int(_unpowered_shop_clear(t, m, vp))
		var b: Dictionary = c.building(shop)
		b["wear"] = 90
		b["fire"] = 12
		c.power.refresh(c)
		s.enqueue(Commands.set_target(s.tick, shop, 10))
		_ticks(m, 2)
		m.select_building(shop)
		m.hud.toast("Teleported to 17873, 4557.")
		var hc = m.hud_colony
		for i in 3:
			m._process(0.3)                           # HUD refresh + badge placement
			_settle(hc)
		t.check(hc.panel.visible and hc.auto.visible and hc.auto.values.target.text == "10", "%s: machine shop panel + automation (Stop at 10) not shown" % vp)
		t.check(not m.minimap.visible, "%s: minimap still shown under the open panel" % vp)
		var pr: Rect2 = hc.panel.get_global_rect()
		var view := Rect2(Vector2.ZERO, Vector2(vp))
		t.check(view.encloses(pr), "%s: panel %s off screen" % [vp, pr])
		t.check(not pr.intersects(hc._res_bar.get_global_rect()), "%s: panel %s over the resource bar %s" % [vp, pr, hc._res_bar.get_global_rect()])
		t.check(not pr.intersects(hc._hotbar_rect()), "%s: panel %s over the hotbar / pack box %s" % [vp, pr, hc._hotbar_rect()])
		var badge: Label = m.hud.status_label
		t.check(badge.visible, "%s: speed/zoom badge hidden" % vp)
		# QA V-13: the toast is its own bubble (hud.toast_box), no longer the badge's text
		t.check(m.hud.toast_box.visible and m.hud._toast_label.text.contains("Teleported"), "%s: toast lost: '%s'" % [vp, m.hud._toast_label.text])
		var bs: Vector2 = badge.get_combined_minimum_size()
		var br := Rect2(Vector2(badge.get_global_rect().end.x - bs.x, badge.get_global_rect().position.y), bs)
		t.check(not br.intersects(pr), "%s: badge %s inside the panel %s" % [vp, br, pr])
		t.check(not br.intersects(hc._res_bar.get_global_rect()), "%s: badge %s over the resource bar" % [vp, br])
		# N with the panel open shows the minimap; the panel moves under it
		m.toggle_minimap()
		for i in 2:
			m._process(0.3)
			_settle(hc)
		t.check(m.minimap.visible, "%s: N did not show the minimap over an open panel" % vp)
		pr = hc.panel.get_global_rect()
		var mm: Rect2 = m.minimap.get_global_rect()
		t.check(view.encloses(pr), "%s: panel %s off screen under the minimap" % [vp, pr])
		if mm.end.y + 7 * k + pr.size.y <= vp.y:     # room for it under the minimap (else it stays on screen)
			t.check(not pr.intersects(mm), "%s: panel %s over the minimap %s" % [vp, pr, mm])
		m.deselect()
		m._process(0.3)
		t.check(m.minimap.visible == m.prefs.minimap, "%s: minimap state after closing the panel" % vp)
		sv.queue_free()
	ColonyHud.GameTheme.ui_scale = keep
	t.check(limited > 0, "the unpowered shop's panel fitted unscrolled at every size: the tall case was not covered")

## The tallest machine shop panel, on every world: no power, no way there for its workers, worn, a fire. Which lines a
## shop showed used to depend on the random ground, so only a few runs met the panel over the pack box.
## True = its details scroll (the panel would not have fitted above the hotbar / pack box).
func _unpowered_shop_clear(t, m, vp: Vector2i) -> bool:
	var s = m.sim
	var c = s.colony
	var hc = m.hud_colony
	var h: Vector2i = s.hero_tile()
	var b := _building(s, "machine_shop", posmod(h.x + 20, Defs.WORLD_W), h.y + 40)
	# closed-off: the mark alone, on open land, is no red line any more; water all round it is (test_uifix_hud does the same)
	for y in range(int(b.y) - 1, int(b.y) + int(b.h) + 1):
		for x in range(int(b.x) - 1, int(b.x) + int(b.w) + 1):
			if not Rect2i(int(b.x), int(b.y), int(b.w), int(b.h)).has_point(Vector2i(x, y)):
				s.world.set_tile(x, y, Defs.Terrain.WATER)
	b["wear"] = 90
	b["fire"] = 12
	c.power.refresh(c)
	s.enqueue(Commands.set_target(s.tick, int(b.id), 10))
	_ticks(m, 2)
	m.select_building(int(b.id))
	for i in 3:
		m._process(0.3)
		b["unreach"] = c.tick + 100000                # set again: the colony may clear it on a tick
		hc.show_building(s, int(b.id))
		_settle(hc)
	# v034-join: a narrower card fits unscrolled at all three sizes. So it also gets more lines, one at a time, until its
	# details scroll; every check below holds at every step.
	for more in 9:
		if more > 0:
			hc._info.text += "\nOne more line."
			_settle(hc)
		if _shop_checks(t, hc, vp, more):
			break
	var scrolled: bool = hc._info_box.vertical_scroll_mode != ScrollContainer.SCROLL_MODE_DISABLED
	m.deselect()
	m._process(0.3)
	return scrolled

## The checks on the shop's card as it stands now, with `more` lines added. True = its details scroll.
func _shop_checks(t, hc, vp: Vector2i, more: int) -> bool:
	var pr: Rect2 = hc.panel.get_global_rect()
	var bottom: Rect2 = hc._hotbar_rect()
	var ib: ScrollContainer = hc._info_box
	var full: float = hc._info.get_combined_minimum_size().y
	var scrolls := ib.vertical_scroll_mode != ScrollContainer.SCROLL_MODE_DISABLED
	print("  unpowered shop %s +%d lines: panel %s, hotbar / pack box %s, details %d of %d px, scroll %s" % [vp, more, pr, bottom, int(ib.size.y), int(full), scrolls])
	t.check(hc.panel.visible and hc._alert.visible, "%s: unpowered shop: panel %s, red line %s" % [vp, hc.panel.visible, hc._alert.visible])
	t.check(hc._why.text.contains("No power"), "%s: the loose shop has power: %s" % [vp, hc._why.text])
	t.check(Rect2(Vector2.ZERO, Vector2(vp)).encloses(pr), "%s: unpowered shop panel %s off screen" % [vp, pr])
	t.check(not pr.intersects(hc._res_bar.get_global_rect()), "%s: unpowered shop panel %s over the resource bar" % [vp, pr])
	t.check(not pr.intersects(bottom), "%s: unpowered shop panel %s over the hotbar / pack box %s" % [vp, pr, bottom])
	t.check(not pr.intersects(hc.badge_rect()), "%s: unpowered shop panel %s over the speed badge %s" % [vp, pr, hc.badge_rect()])
	for w: Control in [hc._title, hc._alert, hc._hint]:
		t.check(not w.visible or pr.encloses(w.get_global_rect()), "%s: %s outside the panel %s" % [vp, w.get_global_rect(), pr])
	if scrolls:
		# small-9: the reason stands above the details now, so the two together are at least INFO_MIN, and one line scrolls
		var read: float = ib.size.y + hc._why.size.y + ColonyHud.GameTheme.px(2)
		t.check(read >= ColonyHud.GameTheme.px(ColonyHud.INFO_MIN) - 0.5 and ib.size.y >= ColonyHud.GameTheme.px(ColonyHud.INFO_LINE) - 0.5,
			"%s: details squeezed to %s, reason %s" % [vp, ib.size, hc._why.size])
		t.check(ib.get_v_scroll_bar().max_value >= full - 0.5, "%s: can't scroll to the last line" % vp)
	else:
		t.check(ib.size.y >= full - 0.5, "%s: details cut with no scroll bar" % vp)
	return scrolls
