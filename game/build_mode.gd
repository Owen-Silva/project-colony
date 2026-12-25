extends "res://game/command_mode.gd"
## Build mode (lane buildmode, 2026-12-06; DESIGN "Build mode"). Owen: "I want to build from like a special build
## map or something, not as the person". Key 1 (menu bar slot 1) switches to the same zoomed-out LIVE world view as
## command mode (this script extends game/command_mode.gd and reuses its free camera: WASD / arrows, middle-drag,
## left-drag, screen edge, wheel zoom 0.25..2; the hero stands, the world keeps running) with a building picker
## docked at the left (ui/build_dock.gd).
##   - The building in hand (main.build_kind, the same hand as the hero's) follows the cursor as main's ghost:
##     green where it can go, red where it can't with the reason (main._update_ghost_at -> sim.placement_error,
##     the one rule set; Build mode only drops the hero's 8-tile reach).
##   - Left click places it anywhere in the build zone: main.try_place(), the very `place` command the hero's
##     right-click sends. A left drag pans. Roads (the row-type build) drag a run instead (one `road` command, L-shaped).
##   - Valid spots light up for buildings with a placement rule: mines (ore / coal deposits with ore left).
##     The build zone (COLONY_RADIUS round the crate) is outlined while the mode is on.
##   - v0.2.3 outposts (lane out-ui): the zone outline adds my outpost claims (circles); allowed kinds light their
##     spots inside claims too (Outposts.in_land). An outpost in hand shows its claim ring at the ghost: green where
##     it fits, red where it doesn't, the reason in the ghost's tip (sim.placement_error -> Outposts.outpost_error).
##   - Right-click or Esc drops the building in hand (right-click with the road tool on a road takes that road up);
##     Esc again leaves (the camera glides back to the hero).
##   - With an empty hand a left click on a building or site opens its panel ("Cancel construction (refund)"), and
##     holding it there takes the building down (the hero's own ring and time, main.hold_to_remove; no reach here);
##     Del / Backspace cancels the construction site under the cursor (the `cancel` command, refunded).
## main.gd hooks (each tagged "# lane buildmode:"): _ready (setup), _free_cam (camera while steering), the menu
## registry's "build" slot, _unhandled_input, _screen_key, escape(), _update_ghost (no reach, hidden over the dock),
## _sync_hand (the dock's framed row).

const BuildDock = preload("res://ui/build_dock.gd")
const Contract = preload("res://ui/contract.gd")
const Commands = preload("res://sim/commands.gd")
const GameMenuBar = preload("res://ui/menu_bar.gd")
const Industry = preload("res://sim/industry.gd")   # road_run: the tiles one road command lays
const ColonyHud = preload("res://ui/colony_hud.gd")   # lane v021-uipolish: family_keeps (a family's own site stays)
const Outposts = preload("res://sim/outposts.gd")   # v0.2.3 outposts (lane out-ui): claims, the claim-ring preview
const RING_OK := Color(0.35, 1.0, 0.45)            # v0.2.3: the outpost ghost's claim ring where it fits
const RING_BAD := Color(1.0, 0.3, 0.22)            # ... and where it doesn't (the ghost tip says why)

const REFRESH_S := 0.5           # dock lock states / highlight redraw at least this often

var dock                         # ui/build_dock.gd
var _dock_card := Rect2()         # ui-left 3: the clock card's rect then (it grows a line: "Night soon", a storm)
var _aim_at := Vector2.INF        # lane click-1222: the pointer the dock waits for, and how long it has rested (_aiming)
var _aim_s := 0.0
var _dock_strip := INF            # A16: the top of the squad buttons over the dock's column then (INF = none there)
var _dock_bar := Rect2()          # lane v023-phonebanner: the resource bar's rect the dock was last laid out against
var _place_press := false        # a left press with a building in hand: released without a drag = place
var _row_on := false             # a road row being dragged
var _row_from := Vector2i.ZERO
var _row_to := Vector2i.ZERO
var _drawn_key := ""             # what the preview last drew (redraw only on change, or every REFRESH_S)
var _refresh_t := 0.0
var highlight_tiles := 0         # tiles lit as valid spots (= _hl.size(); tests read it)
var _hl: Array = []              # [tile, inside the zone] per lit deposit tile (rebuilt when the draw key changes)

func setup(m) -> void:
	main = m
	name = "BuildMode"
	m.add_child(self)
	preview = Node2D.new()
	preview.name = "BuildPreview"
	preview.draw.connect(_draw_preview)
	m.world_root.add_child(preview)
	m.world_root.move_child(preview, m.colony_view.get_index())   # above the y-sorted world, under the ghost
	_build_ui()
	set_process(false)
	set_process_input(false)
	var win: Window = m.get_window()
	if win != null:
		win.mouse_exited.connect(func(): _mouse_in = false)

# --- API ------------------------------------------------------------------------------------------------

func enter() -> void:
	if active or main.sim == null or main.title.visible:
		return
	if main.command != null and main.command.steering():
		main.command.leave(true)          # one free camera at a time
	super.enter()
	if not active:
		return
	if main.selection != null:
		main.selection.clear()            # right-click drops the hand here, never orders people
	sync_hero_bars()                  # first: the squad buttons come down to where the bars were, and the dock ends above them
	_layout()                         # lane v023-phonebanner: below the bar as it is now (phone widths)
	sync_hand()
	_drawn_key = ""
	_collect_spots()
	preview.queue_redraw()

func leave(instant := false) -> void:
	_row_on = false
	_place_press = false
	super.leave(instant)
	sync_hero_bars()
	_drawn_key = ""
	_hl.clear()
	highlight_tiles = 0
	if preview != null:
		preview.queue_redraw()

## Esc while on: drop a drag, else the building in hand, else leave. False = off.
func escape() -> bool:
	if not active:
		return false
	if _row_on or _drag != 0:
		_end_drags()
		return true
	if main.build_kind != "":
		main.set_hand("")
		return true
	leave()
	return true

## Keys while on (main._screen_key, after the digits): Del / Backspace cancel the site under the cursor; R with a
## building in hand says it can't turn (no building rotates yet; with an empty hand R is still Tech).
func handle_key(e: InputEventKey) -> bool:
	if not active or main.map_view.visible:
		return false
	match e.physical_keycode:
		KEY_DELETE, KEY_BACKSPACE:
			cancel_site_at(main._mouse_pos())
			return true
		KEY_R:
			if main.build_kind != "":
				main.hud.toast("Buildings don't rotate (yet)")
				return true
	return false

## Mouse while on (main._unhandled_input calls it first). Every button / wheel event is used.
func handle_input(e: InputEvent) -> bool:
	if not active or not (e is InputEventMouseButton):
		return false
	if not e.pressed:
		_release(e.button_index, e.position)
		return true
	var kind: String = main.build_kind
	match e.button_index:
		MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN:
			_wheel(e.button_index == MOUSE_BUTTON_WHEEL_UP, e.position)
		MOUSE_BUTTON_MIDDLE:
			_start_pan(MOUSE_BUTTON_MIDDLE, e.position)
		MOUSE_BUTTON_LEFT:
			if kind == Contract.ROAD:
				_row_on = true
				_row_from = main.screen_to_tile(e.position)
				_row_to = _row_from
				preview.queue_redraw()
			elif kind != "":
				_start_pan(MOUSE_BUTTON_LEFT, e.position)
				_place_press = true
			else:
				_start_pan(MOUSE_BUTTON_LEFT, e.position)
				_press_building(e.position)   # v030-clicks 7: click opens it, hold takes it down, drag pans
		MOUSE_BUTTON_RIGHT:
			if _row_on:
				_end_drags()
			elif kind != "":
				if not main.take_up_road(main.screen_to_tile(e.position)):   # the road tool on a road takes it up
					main.set_hand("")         # drop the building in hand
			else:
				main.deselect()
	return true

## main._process: the camera for this frame (command mode's), plus the road row and the highlight redraw.
func camera_px(hero_px: Vector2, delta: float) -> Vector2:
	var p := super.camera_px(hero_px, delta)
	if active:
		if _row_on:
			_row_to = main.screen_to_tile(main._mouse_pos())
		_refresh_t += delta
		if _refresh_t >= REFRESH_S:
			_refresh_t = 0.0
			_drawn_key = ""
			dock.refresh(main.sim)
			if _bar_rect() != _dock_bar or _clock_rect() != _dock_card or _strip_top() != _dock_strip:   # lane v023-phonebanner: the bar re-fit after a resize (it moves under the card)
				if _aiming():
					_aim_s += REFRESH_S
				else:
					_layout_dock(true)
					_aim_at = Vector2.INF
		var key := _draw_key()
		if key != _drawn_key:
			_drawn_key = key
			_collect_spots()
			preview.queue_redraw()
	return p

## "Not as the person": the hero's Health bar (survival HUD) and Pack bar (colony HUD) hide while the mode is on and
## come back on leaving; the rest of the HUD stays. main._update_hud calls this after its refresh (which re-shows the
## pack bar every 0.25 s); enter() and leave() call it at once.
func sync_hero_bars() -> void:
	var off: bool = active or main.hero_away()   # SPACE: and while he is not on the planet I look at
	var hs = main.get("hud_survival")
	var hc = main.get("hud_colony")
	if hs != null and hs.hp_bar != null:
		hs.set_hp_hidden(off)       # the HUDs also hide them while the map is up (lane polish)
	if hc != null and hc.pack_box != null:
		hc.set_pack_hidden(off)

## The dock's framed row follows the hand (main._sync_hand).
func sync_hand() -> void:
	if dock == null:
		return
	dock.set_hand(main.build_kind, int(main.get("build_lv")) if main.get("build_lv") != null else -1)   # v0.2.4 wire: the strip follows the hand's level
	if main.build_kind != "":
		dock.show_row(main.build_kind)
	_drawn_key = ""

## True while the point is over Build mode's own UI (the ghost hides there; clicks there never place).
func over_ui(sp: Vector2) -> bool:
	return active and ui.visible and dock.visible and dock.get_global_rect().has_point(sp)

## Del: the construction site under a screen point is cancelled (refund). Finished buildings are left alone
## (taking one down is a deliberate hold of the left button). True = a cancel was sent.
func cancel_site_at(sp: Vector2) -> bool:
	var bid: int = int(main.building_under(sp)[0])   # v030-clicks 9: a tall building counts where it is drawn
	if bid == 0:
		return false
	var mc = my_colony()
	var b = mc.building(bid) if mc != null else null
	if b == null and MeView.is_mp(main.sim):
		main.hud.toast("That site is not yours")   # MP-VIEW: another colony's building (no cancel for others)
		return false
	if b == null or b.done:
		main.hud.toast("Del cancels a building site. Hold left click on a finished building to take it down")
		return false
	var keeps := ColonyHud.keeps_toast(main.sim, b)   # lane v021-uipolish: a family's own site (jobs on) stays, a company's too
	if keeps != "":
		main.hud.toast(keeps)
		return false
	main.sim.enqueue(Commands.cancel(main.sim.tick, bid))
	main.ui_sound("ui_cancel")
	main.hud.toast("Construction cancelled (refunded)")
	if main.selected_id == bid:
		main.deselect()
	return true

# --- Input helpers ------------------------------------------------------------------------------------------

## Releases arrive twice (here from _input and from handle_input): the second call is a no-op.
func _release(button: int, pos: Vector2) -> void:
	if button == MOUSE_BUTTON_LEFT and _row_on:
		_row_on = false
		lay_row(_row_from, main.screen_to_tile(pos))
		preview.queue_redraw()
		return
	if button == MOUSE_BUTTON_LEFT and _place_press:
		var click: bool = _drag == MOUSE_BUTTON_LEFT and not _panning and pos.distance_to(_press) <= DRAG_PX
		_place_press = false
		_drag = 0
		_panning = false
		_press = Vector2.INF
		if click and main.build_kind != "" and not over_ui(pos):
			main._update_ghost_at(pos)
			main.try_place()                  # the hero's own place command (sim.placement_error decides)
		return
	super._release(button, pos)

func _end_drags() -> void:
	super._end_drags()
	_place_press = false
	if _row_on:
		_row_on = false
		preview.queue_redraw()

## Command mode's tool keys / buttons don't exist here.
func _sync_tools() -> void:
	pass

# --- Roads: a dragged run --------------------------------------------------------------------------------------

## The tiles a drag from a to b lays: the sim's own road run (Industry.road_run: along x, then along y; capped).
static func row_tiles(a: Vector2i, b: Vector2i) -> Array:
	return Industry.road_run(a.x, a.y, b.x, b.y)

## One `road` command for the whole run (the command the sim already takes for runs; it skips tiles it can't pave),
## sent when main.road_error allows at least one tile of it. True = sent.
func lay_row(a: Vector2i, b: Vector2i) -> bool:
	var first_err := ""
	for p in row_tiles(a, b):
		var err: String = main.road_error(p)
		if err == "":
			main.sim.enqueue(Commands.road(main.sim.tick, a.x, a.y, b.x, b.y))
			main.ui_sound("ui_road")
			return true
		if first_err == "":
			first_err = err
	if first_err != "":
		main.hud.toast(main.refusal_words(first_err, "Can't lay road: "))
	return false

# --- Drawing --------------------------------------------------------------------------------------------------

## Redraw key: the visible tile rect, zoom, hand, row ends (the preview only redraws when one changes).
func _draw_key() -> String:
	var tl: Vector2i = main.screen_to_tile(Vector2.ZERO)
	var k := "%d,%d,%s,%s,%s,%s,%s" % [tl.x, tl.y, main.zoom, main.build_kind, _row_on, _row_from, _row_to]
	if main.build_kind == Outposts.KIND:          # v0.2.3: the claim ring follows the ghost
		k += ",%s,%s,%s" % [main.ghost_tile, main.ghost_ok, main.colony_view.ghost_kind]
	if _row_on:                                   # the row's colours follow the hero into the water
		k += "," + String(MeView.swim_why(main.sim, main.me))
	var mc = my_colony()
	return k + ",%d" % (Outposts.claims_of(mc).size() if mc != null else 0)

func _draw_preview() -> void:
	if not active or main.sim == null or my_colony() == null:
		return
	var cv = main.colony_view
	var z: float = main.zoom
	var k := maxf(1.0, 1.0 / maxf(z, 0.01))
	var c = my_colony()                   # MP-VIEW: MY build zone (single player: sim.colony)
	var R := Defs.COLONY_RADIUS
	# The build zone: the square COLONY_RADIUS round the crate (Defs.tile_dist is Chebyshev).
	var zr := Rect2(cv._tile_pos(c.home.x - R, c.home.y - R), Vector2(2 * R + 1, 2 * R + 1) * TPX)
	preview.draw_rect(zr.grow(k), P.INK, false, k)
	preview.draw_rect(zr, P.BRASS[2], false, 2.0 * k)
	for e in Outposts.claims_of(c):               # v0.2.3: my claims are build zone too (allowed kinds)
		_ring(cv, e.c, int(e.r), P.BRASS[2], k)
	var gr := ghost_ring()
	if not gr.is_empty():
		_ring(cv, gr[0], gr[1], RING_OK if gr[2] else RING_BAD, k)
	for e in _hl:
		var r := Rect2(cv._tile_pos(e[0].x, e[0].y), Vector2(TPX, TPX))
		preview.draw_rect(r, Color(0.35, 1.0, 0.45, 0.30 if e[1] else 0.10))
		preview.draw_rect(r.grow(-k * 0.5), Color(0.55, 1.0, 0.6, 0.9 if e[1] else 0.3), false, k)
	if _row_on:
		for p in row_tiles(_row_from, _row_to):
			var ok: bool = main.road_error(p) == ""
			var r := Rect2(cv._tile_pos(p.x, p.y), Vector2(TPX, TPX))
			preview.draw_rect(r, Color(0.3, 1.0, 0.4, 0.25) if ok else Color(1.0, 0.25, 0.2, 0.35))
			preview.draw_rect(r, Color(0.3, 1.0, 0.4) if ok else Color(1.0, 0.3, 0.2), false, k)

## Valid spots for the building in hand: for a mine, every deposit tile with ore left in view (brighter inside the
## build zone). The ghost (sim.placement_error) stays the judge; this only shows where to look.
func _collect_spots() -> void:
	_hl.clear()
	var kind: String = main.build_kind
	if active and main.sim != null and my_colony() != null and kind != "" and Defs.has_kind(kind) and Defs.bdef(kind).get("deposit", false):
		var c = my_colony()
		var vs: Vector2 = main.get_viewport().get_visible_rect().size
		var tl: Vector2i = main.screen_to_tile(Vector2.ZERO)
		var w := int(ceil(vs.x / main.zoom / TPX)) + 2
		var h := int(ceil(vs.y / main.zoom / TPX)) + 2
		for d in main.sim.world.deposits_in_rect(tl.x - 1, tl.y - 1, w, h):
			if c.deposit_left(int(d.id)) <= 0:
				continue
			for p in d.tiles:
				var t := Vector2i(posmod(int(p.x), Defs.WORLD_W), int(p.y))
				_hl.append([t, Outposts.in_land(c, t)])   # v0.2.3: the home square or one of my claims
	highlight_tiles = _hl.size()

## v0.2.3 outposts: [centre tile, radius, fits] of the outpost ghost's claim ring, or [] (no outpost ghost up).
func ghost_ring() -> Array:
	if not active or main.build_kind != Outposts.KIND or main.colony_view.ghost_kind != Outposts.KIND:
		return []
	return [claim_centre(main.ghost_tile), outpost_r(), bool(main.ghost_ok)]

## The claim's centre for an outpost placed with its top-left at t (the footprint's centre tile, as the sim).
static func claim_centre(t: Vector2i) -> Vector2i:
	var s: Vector2i = Defs.bdef(Outposts.KIND).size if Defs.has_kind(Outposts.KIND) else Vector2i(2, 2)
	return Vector2i(posmod(t.x + s.x / 2, Defs.WORLD_W), t.y + s.y / 2)

## OUTPOST_R (research/outposts-design.md rule 3), read from the sim (Outposts or Defs), 42 until it lands there.
static func outpost_r() -> int:
	for sc in [Outposts, Defs]:
		var m: Dictionary = (sc as Script).get_script_constant_map()
		if m.has("OUTPOST_R"):
			return int(m.OUTPOST_R)
	return 42

## A claim ring (the tiles dx*dx+dy*dy <= r*r: radius r + 0.5 round the centre tile's middle), ink under colour.
func _ring(cv, c: Vector2i, r: int, col: Color, k: float) -> void:
	var o: Vector2 = cv._tile_pos(c.x, c.y) + Vector2(TPX, TPX) * 0.5
	var rad := (r + 0.5) * TPX
	var n := maxi(32, ceili(TAU * (r + 0.5) / 2.0))
	preview.draw_arc(o, rad, 0.0, TAU, n, P.INK, 3.0 * k)
	preview.draw_arc(o, rad, 0.0, TAU, n, col, 2.0 * k)

# --- Dock + frame ---------------------------------------------------------------------------------------------

func _build_ui() -> void:
	ui = CanvasLayer.new()
	ui.name = "BuildUI"
	ui.layer = 5
	ui.visible = false
	main.add_child(ui)
	var root := Control.new()
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var scaler := GameTheme.apply(root)
	scaler.rescaled.connect(func(_s): _layout())
	ui.add_child(root)
	frame = Control.new()                     # the brass screen frame command mode draws (the mode's tell)
	frame.name = "Frame"
	frame.set_anchors_preset(Control.PRESET_FULL_RECT)
	frame.mouse_filter = Control.MOUSE_FILTER_IGNORE
	frame.draw.connect(_draw_frame)
	frame.resized.connect(frame.queue_redraw)
	root.add_child(frame)
	dock = BuildDock.new()
	dock.picked.connect(func(id: String): main.set_hand(id, true, dock.level_of_pick(id)))   # v0.2.4 wire: the strip's level
	root.add_child(dock)
	root.resized.connect(_layout)
	_layout()

## The colony HUD's resource bar on screen (empty: no colony HUD or the bar hidden).
func _bar_rect() -> Rect2:
	var hc = main.get("hud_colony")
	if hc != null and is_instance_valid(hc) and hc.has_method("top_rect"):
		return hc.top_rect()
	return Rect2()

## A16: the top of the squad buttons that reach over the dock's column (phone widths, or many squads), INF = none does.
func _strip_top() -> float:
	var top := INF
	var chips = main.get("squad_chips")
	if chips != null and is_instance_valid(chips):
		for r: Rect2 in chips.strip_rects():
			if r.position.x < 6.0 * GameTheme.ui_scale + dock.get_combined_minimum_size().x:
				top = minf(top, r.position.y)
	return top

## The planet + clock card (top left) on screen, empty while hidden.
func _clock_rect() -> Rect2:
	var hs = main.get("hud_survival")
	var pc = hs.get("_card") if hs != null else null
	return pc.get_global_rect() if pc is Control and pc.is_visible_in_tree() else Rect2()

## Lane click-1222: true while moving the dock to the clock card's new end would pull a chip or a row away from under
## the pointer, so a click aimed at it would hit its neighbour or nothing. The dock then waits: it moves at the next
## refresh after the pointer leaves, or once it has rested for AIM_S (a phone's last tap stays where it was).
## Rows stay under the pointer when the dock moves down (dock.follow_clock), so only the part above them waits then.
const AIM_S := 6.0
func _aiming() -> bool:
	var card := _clock_rect()
	var p: Vector2 = main._mouse_pos()
	if card.position != _dock_card.position or card.size.y == _dock_card.size.y or not over_ui(p):
		return false
	if p != _aim_at:
		_aim_at = p
		_aim_s = 0.0
	return _aim_s < AIM_S and (card.end.y < _dock_card.end.y or p.y < dock.scroll.get_global_rect().position.y)

## The dock: left edge, below the planet card, down to just above the menu bar's reserve (never over the bar), or above
## the squad buttons where they reach over its column.
func _layout() -> void:
	var chips = main.get("squad_chips")
	if chips != null and is_instance_valid(chips):
		chips.refresh()                   # where they are now, not a quarter second ago
	_layout_dock(false)

func _layout_dock(follow_clock: bool) -> void:
	if dock == null or not dock.is_inside_tree():
		return
	var k := float(GameTheme.ui_scale)
	var vs: Vector2 = main.get_viewport().get_visible_rect().size
	var top := 6.0 * k
	var old_card := _dock_card
	_dock_card = _clock_rect()
	if _dock_card.has_area():
		top = maxf(top, _dock_card.end.y + 4.0 * k)
	var bottom := vs.y - float(GameMenuBar.RESERVE_ART + 4) * k
	dock.refresh(main.sim)
	_dock_strip = _strip_top()
	bottom = minf(bottom, _dock_strip - 4.0 * k)
	var wmin: float = dock.get_combined_minimum_size().x
	# Lane v023-phonebanner: at phone widths (393 / 320) the resource bar sits under the clock card, across the
	# dock's column: start below the bar.
	# ui-left 3: the dock is wider than the card, so on a desktop too the bar's last line ("Approval") lay across the
	# dock's top right corner: measured against the dock's own right edge.
	_dock_bar = _bar_rect()
	if _dock_bar.has_area() and _dock_card.has_area() and _dock_bar.position.x < 6.0 * k + wmin \
			and _dock_bar.end.y > top and _dock_bar.position.y < bottom:
		top = _dock_bar.end.y + 4.0 * k
	var moved := follow_clock and old_card.position == _dock_card.position and old_card.size.y != _dock_card.size.y
	dock.follow_clock(roundi(top - dock.position.y) if moved else 0)
	dock.position = Vector2(6.0 * k, top)
	dock.size = Vector2(wmin, maxf(bottom - top, 40.0 * k) if main.sim == null or my_colony() != null else 0.0)   # no colony: a card round its one line
	frame.queue_redraw()
