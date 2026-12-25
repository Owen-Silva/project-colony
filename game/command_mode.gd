extends Node
## Command mode (lane command, 2026-12-05; DESIGN "Orders (direct control)", last part). V switches to a
## zoomed-out LIVE world view: the camera leaves the hero (who stands still but keeps any action), pans with
## WASD / arrows (Shift faster), middle-drag, left-drag on empty ground and the screen edge, and zooms with the
## wheel through main.ZOOM_PRESETS within 0.25..2 (anchored at the cursor). The world keeps running below.
## A top-centre "COMMAND" card holds the area tools (Chop Z, Mine X, Gather F, Clear all K; the digits belong to
## the menu bar, where 2 = command mode): an armed tool + left drag marks an open, standalone work area
## (Orders.cmd_area); the tool stays armed until right-click / Esc / its key again.
## Lane qol-zones: Erase C (same card, red): a drag removes every area the box touches, a click the area under the
## cursor (one Orders.cmd_edit "area_remove" each); Delete / Backspace removes the area whose right-click menu is
## open (ui/area_menu.gd).
## Selecting and ordering people (and the right-click area menu) stay with game/selection_layer.gd.
## V or Esc leaves: the camera glides back to the hero and the player's zoom comes back.
## API (stable; the menu bar calls it too): active, is_active(), tool, enter(), leave(instant), toggle(),
## steering(), camera_px(), hero_local(), handle_input(), handle_key(), escape().
##
## main.gd hooks (each tagged "# lane command:"): _ready (setup), _process (camera_px while steering, hero
## drawn where it stands), _unhandled_input (handle_input first while active), _screen_key (V toggles; the
## tool keys via handle_key), escape(), _send_move_intent (no move intents while steering).
## Cost: nothing per frame while off (no _process; _input only while on); the card / frame redraw only on
## change; the area preview draws only while a drag is open.

const Defs = preload("res://sim/defs.gd")
const Orders = preload("res://sim/orders.gd")
const AreaStyle = preload("res://game/area_style.gd")
const GameTheme = preload("res://ui/game_theme.gd")
const P = preload("res://game/art/palette.gd")
const PixelFont = preload("res://ui/theme/pixel_font.gd")
const ViewApi = preload("res://sim/citizens/view_api.gd")   # lane cit-view
const MeView = preload("res://game/me_view.gd")
const DistrictLayer = preload("res://game/district_layer.gd")   # lane tower2
const CE = preload("res://sim/econ/commands_econ.gd")
const DE = preload("res://sim/econ/defs_econ.gd")
const EconUi = preload("res://ui/econ/econ_ui.gd")
const ZoneTool = preload("res://game/zone_tool.gd")   # lane own-levers
const TPX := Defs.TILE_PX

const ZOOM_MIN := 0.25           # command-mode wheel range (inside main.ZOOM_PRESETS)
const ZOOM_MAX := 2.0
const ENTER_ZOOM := 0.5          # entering zooms out to this (kept if the player is already further out)
const ENTER_ZOOM_S := 0.3
const WHEEL_ZOOM_S := 0.18
const GLIDE_S := 0.4             # leaving: back to the hero, ease-out
const PAN_SPEED := 1.1           # key / edge pan, viewport heights per second (screen space)
const PAN_FAST := 2.5            # x PAN_SPEED with Shift
const PAN_SMOOTH := 16.0         # velocity easing (1/s): starts and stops in ~0.1 s
const EDGE_PX := 10.0            # screen-edge scroll band (x ui scale)
const DRAG_PX := 6.0             # screen px before a left press on the ground becomes a pan
## Tool keys in AreaStyle.KINDS order (chop, mine, gather, clear); only while on and the map is shut.
const TOOL_KEYS := [KEY_Z, KEY_X, KEY_F, KEY_K]       # no digit, no letter another control uses
const TOOL_KEY_NAMES := ["Z", "X", "F", "K"]
## Lane qol-zones: the erase tool (C, next to Z X; outside the map C does nothing else). Its drag removes every area
## the rectangle touches (one area_remove each), a plain click the area under the cursor (its label too).
const ERASE_KEY := KEY_C
const ERASE_KEY_NAME := "C"
const CUT_KEY := KEY_U              # v0.2.4 wire: the cut-away view (tall buildings drawn cut down, game/tall_fade.gd)
const CUT_KEY_NAME := "U"
## Lane tower2: the tower district tool (J: no other control uses it). Its drag paints town land where families and
## companies may take more than homes to level 7 (works, farms, storage...); the erase tool takes it away again. The button and the key exist only once the sim would let it
## paint (DistrictLayer.open_for: charter + level 6 researched).
const DISTRICT_KEY := KEY_J
const DISTRICT_KEY_NAME := "J"
const DISTRICT_CHECK_S := 0.5       # how often the research / charter is looked at while the mode is on
const HINT_DISTRICT := "Drag: paint the tower district (outside it only homes grow to level 7)  C: erase parts of it  J again, right-click or Esc: put the tool away  V: leave"
## Lane own-levers: the zone tool. No key: the Zones button, then a row of kinds under the card.
const HINT_ZONE := "Drag: %s  Zones, right-click or Esc: put the tool away  V: leave"
const CUT := "cut"                  # buttons key of the cut-away toggle (not an area tool)
const HINT_IDLE := "Z X F K: area tools  C: erase areas  U: cut-away view  Drag: pan  Click a building: open it  Shift+drag: select  Right-click area: menu (Del removes it)  V/Esc: leave"
const HINT_TOOL := "Drag: mark a %s area  %s again, right-click or Esc: put the tool away  V: leave"
const CREW_TIP := "Citizens run themselves: only the works crew can be selected and ordered.\nClick anyone else to see their family and why they do what they do."
const HINT_ERASE := "Drag: erase every area the box touches  Click: erase the area under the cursor  C again, right-click or Esc: put the tool away  V: leave"
const HINT_ERASE_D := "Drag: erase every area and all tower district the box touches  Click: erase what is under the cursor  C again, right-click or Esc: put the tool away  V: leave"   # lane tower2

var main
var me := 0                      # MP-VIEW: my pid (main._push_me); areas, crew and sites are MY colony's
var active := false
var tool := ""                   # "" or an area kind (Orders.KINDS) or AreaStyle.ERASE (lane qol-zones) or .DISTRICT (tower2)

var _sim                         # the sim command mode started in (a new game / load drops the mode)
var _cx := 0.0                   # camera centre, unwrapped world px (64-bit)
var _cy := 0.0
var _fresh := false              # the next camera_px starts exactly on the hero
var _vx := 0.0                   # key / edge pan velocity, screen px per second
var _vy := 0.0
var _restore_zoom := 2.0
# Zoom tween (wheel / enter): the screen point _z_anchor keeps the world point under it.
var _z_from := 1.0
var _z_to := 1.0
var _z_t := 1.0                  # 0..1, 1 = idle
var _z_dur := WHEEL_ZOOM_S
var _z_anchor := Vector2.ZERO
# Glide back to the hero.
var _gliding := false
var _g_t := 0.0
var _g_x0 := 0.0
var _g_y0 := 0.0
var _g_z0 := 1.0
# Pan drag (left on the ground / middle): the grabbed world point follows the cursor.
var _drag := 0                   # MOUSE_BUTTON_LEFT / MOUSE_BUTTON_MIDDLE, 0 = none
var _press := Vector2.INF
var _panning := false
var _grab_x := 0.0
var _grab_y := 0.0
# v030-clicks 7: a left press on a building. Let go at once = its panel, held = main's take-down ring, moved = a pan.
const CLICK_S := 0.5             # a hold let go after this long (the ring is well up) is a change of mind: nothing opens
var _open_id := 0                # the building under the press, 0 = none (or the press became a pan / was used up)
var _open_t := 0.0               # how long it has been held
var _open_holds := false         # holding takes it down (main.hold_to_remove)
# Area tool drag.
var _area_on := false
var _area_from := Vector2i.ZERO
var _area_to := Vector2i.ZERO
var _area_sp := Vector2.INF        # lane qol-zones: screen point of the area press
var _drew_zoom := 0.0
var tag_rect := Rect2()         # where the box's tag was drawn last, on the screen (tests and shots read it)
var crew_chip: Label               # lane cit-view: "CREW n" on the card while citizens are on (who takes orders)
var _crew_n := -1
# QA 12-10 (crowded top right): the card is placed in the free span of its line (clear of the clock card, the
# STORAGE FULL banner, the minimap, the open building panel and the Speed/Zoom badge), drops to icon + key buttons
# when the full names have no room (names stay in the tooltips), and goes a line lower when even that is blocked.
var _title: Label
var _compact := false
var _full_text := {}               # kind -> "Chop Z"
var _key_text := {}                # kind -> "Z"
const WORD_H := 9                  # map-1222: art px the one-word line adds under the compact card's icon + key
const WORDS_MIN_W := 480           # ... in a window at least this wide (art px); a phone-narrow one keeps the letters alone
var _words := false                # the word line is up
var _work := true                  # lane space2: the work tools show (I have a colony here)
var _place_sig: Array = []         # what the placement last read (re-placed only when it changes)
var _mouse_in := false           # the mouse moved inside the window since entering (edge scroll is armed)

var district: DistrictLayer      # lane tower2: the painted tiles, on the ground while the district tool or eraser is held
var district_open := false       # the tool exists for my colony now
var _district_t := 0.0
var _district_bar: ColorRect
var zones_open := false          # lane own-levers: my town has its charter, so it can paint zones
var zone_layers: Array = []      # one tint per kind, up while a zone tool is held
var zone_card: PanelContainer    # the row of kinds under the card, up while a zone tool is held
var zone_buttons := {}           # zone kind -> Button
var _zone_last: String = AreaStyle.ZONE_KINDS[0]
var _zone_sig := 0               # hash of the painted zones _zone_sets was split from
var _zone_sets := {}             # DE.Z_* -> {tile key: 1}
var _zone_plan_key: Array = []   # [box, tool, tick, me] _zone_planned was worked out for
var _zone_planned := {}
var preview: Node2D              # the area-tool rectangle (world_root, local px)
var ui: CanvasLayer
var card: PanelContainer
var frame: Control
var buttons := {}                # kind -> Button
var _hint_text := ""

func setup(m) -> void:
	main = m
	name = "CommandMode"
	m.add_child(self)
	preview = Node2D.new()
	preview.name = "CommandPreview"
	preview.draw.connect(_draw_preview)
	district = DistrictLayer.new()             # under the preview
	district.colony_of = my_colony
	district.place_of = func(t: Vector2i) -> Array: return [main.colony_view._tile_pos(t.x, t.y), float(TPX), main.zoom]
	var over := CanvasLayer.new()             # lane tower2: over the night grade (layer 1), under the map (3): reads after dark
	over.name = "CommandGround"
	over.layer = 2
	over.follow_viewport_enabled = true       # world coordinates, as the citizens' labels
	m.add_child(over)
	over.add_child(district)
	for kind: String in AreaStyle.ZONE_KINDS:
		if kind != AreaStyle.ZONE_CLEAR:
			var zl := DistrictLayer.new()
			zl.name = "ZoneLayer_" + kind
			zl.colony_of = my_colony
			zl.place_of = district.place_of
			zl.tiles = zone_tiles.bind(ZoneTool.z_of(kind))
			zl.tint = AreaStyle.ZONE_COLOR[kind]
			zl.edge = AreaStyle.ZONE_EDGE[kind]
			over.add_child(zl)
			zone_layers.append(zl)
	over.add_child(preview)
	_build_ui()
	set_process(false)
	set_process_input(false)
	var win: Window = m.get_window()
	if win != null:
		win.mouse_exited.connect(func(): _mouse_in = false)

# --- API ------------------------------------------------------------------------------------------------

## True while the free camera drives the view (on, or gliding back to the hero).
func steering() -> bool:
	if not (active or _gliding):
		return false
	if main.sim != _sim or main.title.visible:
		leave(true)                       # a new game / load / quit to title drops the mode at once
		return false
	return true

func is_active() -> bool:
	return active

func toggle() -> void:
	if active:
		leave()
	else:
		enter()

func enter() -> void:
	if active or main.sim == null or main.title.visible:
		return
	if main.map_view.visible:
		main.close_map()
	_sim = main.sim
	if not _gliding:                      # (V again mid-glide: carry on from where the camera is)
		_restore_zoom = main.zoom
		_fresh = true
		_cx = main.render_px.x
		_cy = main.render_px.y
	_gliding = false
	active = true
	tool = ""
	_vx = 0.0
	_vy = 0.0
	_mouse_in = false
	_end_drags()
	_check_district()
	_zoom_to(minf(_restore_zoom, ENTER_ZOOM), main.screen_center(), ENTER_ZOOM_S)
	set_process_input(true)
	_layout()
	_sync_tools()
	_sync_ui()

## Centre the free camera on a world point (unwrapped world px; the Government roster's Go). Enters command mode
## first if needed; the copy of px nearest the current view is used, so it never pans the long way round the world.
func centre_on(px: Vector2) -> void:
	enter()
	if not active:
		return
	_fresh = false
	_gliding = false
	var wpx := float(Defs.WORLD_W * TPX)
	_cx = _cx + (fposmod(px.x - _cx + wpx * 0.5, wpx) - wpx * 0.5)
	_cy = px.y
	_vx = 0.0
	_vy = 0.0

## Lane tower2: "Paint a tower district" in a building's panel (ui/levels_panel.gd): shuts the panel, turns command mode
## on over that building and picks the tool. From inside command mode the camera stays where it is.
func start_district(id := 0) -> void:
	var c = my_colony()
	var b = c.building(id) if c != null else null
	main.deselect()
	if main.map_view.visible:
		main.close_map()
	if not active:
		main.open_command()
		if active and b != null:
			centre_on(Vector2(float(b.x) + float(b.w) * 0.5, float(b.y) + float(b.h) * 0.5) * TPX)
	if active:
		_check_district()
		if district_open:
			_arm(AreaStyle.DISTRICT)

## Lane tower2: is the tool there for my colony now? The button and its divider show and hide with it.
func _check_district() -> void:
	_district_t = DISTRICT_CHECK_S
	district_open = DistrictLayer.open_for(my_colony())
	var b: Button = buttons.get(AreaStyle.DISTRICT)
	if b != null and b.visible != district_open:
		b.visible = district_open
		_district_bar.visible = district_open
		_hint_text = ""
		_sync_tools()
	if not district_open and tool == AreaStyle.DISTRICT:
		_arm("")
	zones_open = ZoneTool.open_for(my_colony())  # lane own-levers
	var zb: Button = buttons.get(AreaStyle.ZONES)
	if zb != null and zb.visible != zones_open:
		zb.visible = zones_open
	if not zones_open and AreaStyle.is_zone(tool):
		_arm("")

## Lane own-levers: my painted tiles of zone z (the four tints share one split, made again only when the paint changes).
func zone_tiles(c, z: int) -> Dictionary:
	var all := ZoneTool.painted(c)
	var sig := 0 if all.is_empty() else all.hash()
	if sig != _zone_sig:
		_zone_sig = sig
		_zone_sets = ZoneTool.split(all)
	return _zone_sets.get(z, {})

## Leave command mode: glide back to the hero and restore the zoom (instant: at once, no glide).
## The selection and every order stay (no Stop).
func leave(instant := false) -> void:
	if not active and not _gliding:
		return
	var was := active
	active = false
	tool = ""
	_end_drags()
	_close_menu()
	set_process_input(false)
	_z_t = 1.0
	_vx = 0.0
	_vy = 0.0
	if instant or not was:
		_gliding = false
		main._set_zoom(_restore_zoom)
	else:
		_gliding = true
		_g_t = 0.0
		_g_x0 = _cx
		_g_y0 = _cy
		_g_z0 = main.zoom
	_sync_tools()
	_sync_ui()

## Esc while on: close the area menu, else drop a drag / the armed tool, else leave. False = off.
func escape() -> bool:
	if not active:
		return false
	if _close_menu():
		return true
	if _area_on or _drag != 0:
		_end_drags()
		return true
	if tool != "":
		_arm("")
		return true
	leave()
	return true

## Keys while on (from main._screen_key, before the digits): Z X F K arm a tool, C the erase tool (its key again puts it away).
## Never while the map is open (the map has its own keys); the digits are the menu bar's.
func handle_key(e: InputEventKey) -> bool:
	if not active or main.map_view.visible:
		return false
	if e.physical_keycode == CUT_KEY and not e.ctrl_pressed and not e.alt_pressed:   # v0.2.4 wire
		toggle_cut()
		return true
	if e.physical_keycode == ERASE_KEY:          # lane qol-zones
		_arm("" if tool == AreaStyle.ERASE else AreaStyle.ERASE)
		return true
	if e.physical_keycode == DISTRICT_KEY:       # lane tower2
		if not district_open:
			return false
		_arm("" if tool == AreaStyle.DISTRICT else AreaStyle.DISTRICT)
		return true
	var i := TOOL_KEYS.find(e.physical_keycode)
	if i < 0 or i >= AreaStyle.KINDS.size():
		return false
	var kind: String = AreaStyle.KINDS[i]
	_arm("" if tool == kind else kind)
	return true

## Mouse while on (main._unhandled_input calls it first). Every button / wheel event is used, so the hero's
## own controls never act; selecting / ordering / the area menu go through main.selection.
func handle_input(e: InputEvent) -> bool:
	if not active or not (e is InputEventMouseButton):
		return false
	var sel = main.selection
	if not e.pressed:
		if sel != null:
			sel.handle_input(e)               # releases: the selection layer sees them too
		_release(e.button_index, e.position)
		return true
	match e.button_index:
		MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN:
			_wheel(e.button_index == MOUSE_BUTTON_WHEEL_UP, e.position)
		MOUSE_BUTTON_MIDDLE:
			_start_pan(MOUSE_BUTTON_MIDDLE, e.position)
		MOUSE_BUTTON_LEFT:
			if tool != "":
				_close_menu()
				_area_from = _tile_under(e.position)
				_area_to = _area_from
				_area_sp = e.position             # lane qol-zones: the erase tool's click picks by label too
				_area_on = true
				preview.queue_redraw()
			elif sel == null or not sel.handle_input(e):
				_start_pan(MOUSE_BUTTON_LEFT, e.position)
				_press_building(e.position)       # v030-clicks 9: as in Build mode: a click opens it, a hold takes it down
		MOUSE_BUTTON_RIGHT:
			if tool != "":
				_arm("")                      # right-click puts the tool away (and drops its drag)
			elif sel != null:
				sel.handle_input(e)
	return true

## main._process: the camera centre (unwrapped world px) for this frame while steering().
func camera_px(hero_px: Vector2, delta: float) -> Vector2:
	if _fresh:
		_fresh = false
		_cx = hero_px.x
		_cy = hero_px.y
	if _gliding:
		_g_t = minf(_g_t + delta / GLIDE_S, 1.0)
		var e := 1.0 - pow(1.0 - _g_t, 3.0)
		var wpx := float(Defs.WORLD_W * TPX)
		var hx := _g_x0 + (fposmod(hero_px.x - _g_x0 + wpx * 0.5, wpx) - wpx * 0.5)   # the hero copy nearest
		_cx = lerpf(_g_x0, hx, e)
		_cy = lerpf(_g_y0, hero_px.y, e)
		if _g_t >= 1.0:
			_gliding = false
			main._set_zoom(_restore_zoom, _restore_zoom)
			return hero_px
		main._set_zoom(lerpf(_g_z0, _restore_zoom, e), _restore_zoom)
		return Vector2(_cx, _cy)
	var vs: Vector2 = main.get_viewport().get_visible_rect().size
	var c := vs * 0.5
	var mp: Vector2 = main._mouse_pos()
	var can_pan: bool = not (main._modal() or main.map_view.visible)
	# Keys / screen edge -> a smoothed pan velocity (screen px/s, so it feels the same at every zoom).
	var wx := 0.0
	var wy := 0.0
	if can_pan:
		wx = float(int(main._key(KEY_D) or main._key(KEY_RIGHT)) - int(main._key(KEY_A) or main._key(KEY_LEFT)))
		wy = float(int(main._key(KEY_S) or main._key(KEY_DOWN)) - int(main._key(KEY_W) or main._key(KEY_UP)))
		if wx == 0.0 and wy == 0.0 and _mouse_in and _drag == 0 and main.get_window().has_focus():
			var band := EDGE_PX * GameTheme.ui_scale * 0.5
			if mp.x >= 0.0 and mp.y >= 0.0 and mp.x < vs.x and mp.y < vs.y:
				wx = float(int(mp.x > vs.x - band)) - float(int(mp.x < band))
				wy = float(int(mp.y > vs.y - band)) - float(int(mp.y < band))
		if wx != 0.0 and wy != 0.0:
			wx *= 0.7071
			wy *= 0.7071
		var speed := PAN_SPEED * vs.y * (PAN_FAST if main._key(KEY_SHIFT) else 1.0)
		wx *= speed
		wy *= speed
	var k := 1.0 - exp(-delta * PAN_SMOOTH)
	_vx = lerpf(_vx, wx, k)
	_vy = lerpf(_vy, wy, k)
	if absf(_vx) < 0.5 and wx == 0.0:
		_vx = 0.0
	if absf(_vy) < 0.5 and wy == 0.0:
		_vy = 0.0
	var z: float = main.zoom
	var p0x := _cx                   # lane world-fog: where this frame's move started (the soft clamp below)
	var p0y := _cy
	_cx += _vx * delta / z
	_cy += _vy * delta / z
	# Zoom tween: the world point under the anchor stays under it.
	if _z_t < 1.0:
		_z_t = minf(_z_t + delta / _z_dur, 1.0)
		var ez := 1.0 - (1.0 - _z_t) * (1.0 - _z_t)
		var z1 := lerpf(_z_from, _z_to, ez)
		if _z_t >= 1.0:
			z1 = _z_to
		_cx += (_z_anchor.x - c.x) * (1.0 / z - 1.0 / z1)
		_cy += (_z_anchor.y - c.y) * (1.0 / z - 1.0 / z1)
		main._set_zoom(z1, _z_to)
		z = z1
	# Pan drag: the grabbed world point sits under the cursor.
	if _drag != 0:
		if not _panning and mp.distance_to(_press) > DRAG_PX:
			_panning = true
			_drop_press()
		if _open_id != 0:
			_open_t += delta
			if _open_holds and main._left_mode != "decon":   # the hold ran out and took it down: the release opens nothing
				_drop_press()
		if _panning:
			_cx = _grab_x - (mp.x - c.x) / z
			_cy = _grab_y - (mp.y - c.y) / z
	var wf = main.get("world_fog")   # lane world-fog: the free camera stays over my explored land + half a screen
	if wf != null:
		var cc: PackedFloat64Array = wf.clamp_center(_cx, _cy, p0x, p0y, vs, z)
		if cc[0] != _cx:
			_vx = 0.0                # stopped at the edge: no velocity piles up behind it
		if cc[1] != _cy:
			_vy = 0.0
		_cx = cc[0]
		_cy = cc[1]
	_cy = clampf(_cy, 0.0, float(Defs.WORLD_H * TPX))
	if _area_on:
		var t := _tile_at(mp, c, z)
		if t != _area_to or z != _drew_zoom:
			_area_to = t
			preview.queue_redraw()
	_district_t -= delta
	if _district_t <= 0.0:                # lane tower2: researched or chartered while the mode is on
		_check_district()
	_sync_ui()
	return Vector2(_cx, _cy)

## Where the hero is drawn while steering (local px): its copy nearest the camera.
func hero_local(hero_px: Vector2) -> Vector2:
	var cv = main.colony_view
	return Vector2(cv.near_x(hero_px.x), hero_px.y) - cv.origin

# --- Input helpers ------------------------------------------------------------------------------------------

## Releases over the card never reach _unhandled_input: catch them here too (a second call is a no-op).
func _input(e: InputEvent) -> void:
	if e is InputEventKey and e.pressed and not e.echo and e.physical_keycode == KEY_ESCAPE and _esc_here():
		# T-2 (QA run 1): entered by a click on menu slot 2, the first Esc did not leave the mode; it took two. Why the
		# first one went missing is not proven (one guess: the slot under the mouse, or its tooltip, takes the key).
		# Taking Esc here, before the GUI, and running main's own Esc order (dialogs / screens / menu first, then this
		# mode) makes one Esc enough whatever the cause.
		main.escape()
		get_viewport().set_input_as_handled()
		return
	if e is InputEventMouseMotion:
		_mouse_in = true
	elif e is InputEventMouseButton and not e.pressed:
		_release(e.button_index, e.position)

## Esc goes through _input only while this mode is on, no control holds the keyboard (a LineEdit keeps its own Esc
## path) and no modal screen is up (main.escape still decides what closes first).
func _esc_here() -> bool:
	if not active or main.title.visible:
		return false
	var vp := get_viewport()
	if vp != null and vp.gui_get_focus_owner() != null:
		return false
	return not (main.has_method("_modal") and main._modal())

func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_FOCUS_OUT:
		_mouse_in = false
		_drop_press()
		if _drag != 0:
			_drag = 0
			_panning = false

func _release(button: int, pos: Vector2) -> void:
	if button == MOUSE_BUTTON_LEFT and _area_on:
		_area_on = false
		_finish_area(_tile_under(pos), pos)
		preview.queue_redraw()
	elif button == _drag and _drag != 0:
		var click: bool = button == MOUSE_BUTTON_LEFT and not _panning and pos.distance_to(_press) <= DRAG_PX
		var id := _open_id if _open_t < CLICK_S or not _open_holds else 0
		_drop_press()
		_drag = 0
		_panning = false
		_press = Vector2.INF
		if click and main.selection != null:
			main.selection.clear()            # a plain click on open ground: nobody selected, menu shut
			_close_menu()
		if click and id != 0:
			main.use_building(id)             # v030-clicks 7: its panel (a site: Cancel construction), storage: its screen

## v030-clicks 7: after _start_pan(left): note the building there and start main's take-down hold on it.
func _press_building(sp: Vector2) -> void:
	_open_id = int(main.building_under(sp)[0])
	_open_t = 0.0
	_open_holds = _open_id != 0 and main.hold_to_remove(_open_id)

func _drop_press() -> void:
	if _open_id == 0:
		return
	_open_id = 0
	main._left_released()

func _start_pan(button: int, sp: Vector2) -> void:
	_drag = button
	_press = sp
	_panning = button == MOUSE_BUTTON_MIDDLE
	var c: Vector2 = main.screen_center()
	_grab_x = _cx + (sp.x - c.x) / main.zoom
	_grab_y = _cy + (sp.y - c.y) / main.zoom

func _end_drags() -> void:
	_drop_press()
	_drag = 0
	_panning = false
	_press = Vector2.INF
	if _area_on:
		_area_on = false
		preview.queue_redraw()

func _wheel(zoom_in: bool, at: Vector2) -> void:
	var cur: float = _z_to if _z_t < 1.0 else main.zoom
	var nz := cur
	if zoom_in:
		nz = ZOOM_MAX
		for z: float in main.ZOOM_PRESETS:
			if z > cur + 0.001 and z <= ZOOM_MAX:
				nz = z
				break
		nz = maxf(nz, minf(cur, ZOOM_MAX))
	else:
		nz = ZOOM_MIN
		for z: float in main.ZOOM_PRESETS:
			if z < cur - 0.001 and z >= ZOOM_MIN:
				nz = z
		nz = minf(nz, maxf(cur, ZOOM_MIN))
	if absf(nz - cur) > 0.0001:
		_zoom_to(nz, at, WHEEL_ZOOM_S)

func _zoom_to(z: float, anchor: Vector2, dur: float) -> void:
	if absf(z - main.zoom) < 0.0001:
		_z_t = 1.0
		return
	_z_from = main.zoom
	_z_to = z
	_z_t = 0.0
	_z_dur = dur
	_z_anchor = anchor

func _arm(kind: String) -> void:
	if kind != "" and not _work:
		return                               # lane space2: no colony, nobody to do the work
	if _area_on:
		_area_on = false
		preview.queue_redraw()
	tool = kind
	if AreaStyle.is_zone(kind):
		_zone_last = kind
	_sync_tools()

## The selection layer's area menu (lane command-areas): true = a menu was open and is now shut.
func _close_menu() -> bool:
	var sel = main.selection
	if sel == null or not sel.has_method("close_menu"):
		return false
	return sel.close_menu() == true

func _tile_under(sp: Vector2) -> Vector2i:
	return _tile_at(sp, main.screen_center(), main.zoom)

func _tile_at(sp: Vector2, c: Vector2, z: float) -> Vector2i:
	var wx := _cx + (sp.x - c.x) / z
	var wy := _cy + (sp.y - c.y) / z
	return Vector2i(posmod(floori(wx / TPX), Defs.WORLD_W), clampi(floori(wy / TPX), 0, Defs.WORLD_H - 1))

## The dragged rectangle, x the short way round the seam, at most AREA_MAX a side: [x0, y0, w, h, dx<0?].
func _rect(a: Vector2i, b: Vector2i) -> Array:
	var dx := Defs.wrap_dx(b.x, a.x)
	var w := mini(absi(dx) + 1, Orders.AREA_MAX)
	var h := mini(absi(b.y - a.y) + 1, Orders.AREA_MAX)
	var x0 := a.x if dx >= 0 else a.x - w + 1
	var y0 := a.y if b.y >= a.y else a.y - h + 1
	return [x0, y0, w, h, dx < 0, b.y < a.y]

## Release: one open area of the armed kind from the press corner to the (clamped) dragged corner.
func _finish_area(b: Vector2i, sp := Vector2.INF) -> void:
	if tool == "" or main.sim == null:
		return
	var a := _area_from
	if tool == AreaStyle.ERASE:                  # lane qol-zones
		for id in _erase_targets(a, b, sp):
			main.sim.enqueue(Orders.cmd_edit(main.sim.tick, "area_remove", id))   # ids from MY orders only
		if _district_erased(a, b, sp) > 0:
			_paint(_rect(a, b), false)
		return
	var r := _rect(a, b)
	if tool == AreaStyle.DISTRICT:               # lane tower2
		_paint(r, true)
		return
	if AreaStyle.is_zone(tool):                  # lane own-levers
		_paint_zone(r)
		return
	var x2 := posmod(a.x + (1 - int(r[2]) if r[4] else int(r[2]) - 1), Defs.WORLD_W)
	var y2 := a.y + (1 - int(r[3]) if r[5] else int(r[3]) - 1)
	main.sim.enqueue(Orders.cmd_area(main.sim.tick, tool, a.x, a.y, x2, y2))

## Lane tower2: paint / erase the box in MY tower district. The box goes out unwrapped (x may run past the seam: the
## sim wraps each tile), as its two corners are measured before wrapping.
func _paint(r: Array, on: bool) -> void:
	main.sim.enqueue(CE.district_paint(main.sim.tick, int(r[0]), int(r[1]), int(r[0]) + int(r[2]) - 1, int(r[1]) + int(r[3]) - 1, on))

## Lane own-levers: what a drag over the box would do. Kept while the box, the tool and the tick stay the same: the
## preview is drawn every frame.
func _zone_plan(r: Array) -> Dictionary:
	var key := [r.duplicate(), tool, main.sim.tick, me]
	if key != _zone_plan_key:
		_zone_plan_key = key
		_zone_planned = ZoneTool.plan(main.sim, me, my_colony(), r, ZoneTool.z_of(tool))
	return _zone_planned

## Lane own-levers: paint / clear the box in MY zones, leaving out land that is another player's. Nothing is sent when
## no tile would change. main._enq: a guest on this machine paints his own town.
func _paint_zone(r: Array) -> void:
	var pl := _zone_plan(r)
	for b: Rect2i in pl.boxes:
		main._enq(CE.zone_paint(main.sim.tick, b.position.x, b.position.y, b.end.x - 1, b.end.y - 1, ZoneTool.z_of(tool)))
	var say := ZoneTool.after(main.sim, pl, tool)
	if say != "":
		main.hud.toast(say)

## Lane tower2: how many painted tiles the erase tool would take: a click on a work area takes only that area.
func _district_erased(a: Vector2i, b: Vector2i, sp := Vector2.INF) -> int:
	if a == b and not _erase_targets(a, b, sp).is_empty():
		return 0
	var r := _rect(a, b)
	return DistrictLayer.count_in(DistrictLayer.tiles_of(my_colony()), int(r[0]), int(r[1]), int(r[2]), int(r[3]))

## Lane tower2: what the town would have painted after this box: "1,240 of 4,096 tiles".
func district_tag(r: Array) -> String:
	var d := DistrictLayer.tiles_of(my_colony())
	var top := maxi(int(r[1]), 0)                                 # rows above or below the world do not count
	var rows := maxi(mini(int(r[1]) + int(r[3]), Defs.WORLD_H) - top, 0)
	var n: int = d.size() + int(r[2]) * rows - DistrictLayer.count_in(d, int(r[0]), top, int(r[2]), rows)
	return "%s of %s tiles%s" % [EconUi.num(n), EconUi.num(DE.DISTRICT_MAX), ": too many" if n > DE.DISTRICT_MAX else ""]

## Lane qol-zones: the areas the erase tool would remove for a press at tile a and a release at tile b: a plain
## click (same tile) = the one area under the cursor (its label first, as the right-click menu picks; screen point
## sp, INF = the tile only), a drag = every area the dragged rectangle touches. Sorted ids.
func _erase_targets(a: Vector2i, b: Vector2i, sp := Vector2.INF) -> Array:
	var orders = my_orders()
	if orders == null or orders.areas.is_empty():
		return []
	if a == b:
		var id := 0
		var sel = main.selection
		if sp != Vector2.INF and sel != null and sel.has_method("area_hit"):
			id = int(sel.area_hit(sp, true))
		else:
			id = orders.area_at(a.x, a.y)
		return [id] if id != 0 else []
	var r := _rect(a, b)
	return orders.areas_touching(int(r[0]), int(r[1]), int(r[2]), int(r[3]))

# --- Drawing --------------------------------------------------------------------------------------------------

func _draw_preview() -> void:
	if not _area_on or tool == "":
		return
	var cv = main.colony_view
	var z: float = main.zoom
	_drew_zoom = z
	var r := _rect(_area_from, _area_to)
	var w: int = r[2]
	var h: int = r[3]
	var rect := Rect2(cv._tile_pos(int(r[0]), int(r[1])), Vector2(w, h) * TPX)
	var k := maxf(1.0, 1.0 / maxf(z, 0.01))
	var tk := maxf(k, float(GameTheme.ui_scale) / maxf(z, 0.01))   # lane tower2: the tag is never smaller than the HUD's text
	var col := AreaStyle.color(tool)
	if tool == AreaStyle.ERASE:                  # lane qol-zones: red box, the areas it would remove washed red
		var ids := _erase_targets(_area_from, _area_to, _area_sp)
		for id in ids:
			var ar: Dictionary = my_orders().areas[id]
			var ar_rect := Rect2(cv._tile_pos(int(ar.x), int(ar.y)), Vector2(int(ar.w), int(ar.h)) * TPX)
			preview.draw_rect(ar_rect, Color(col, 0.28))
			_dashed(preview, ar_rect, k, col)
		if _area_from != _area_to:
			preview.draw_rect(rect, Color(col, 0.10))
			_dashed(preview, rect, k, col)
		var what := "no area here" if ids.is_empty() else ("1 area" if ids.size() == 1 else "%d areas" % ids.size())
		var gone := _district_erased(_area_from, _area_to, _area_sp)      # lane tower2
		if gone > 0:
			var tiles := "%s district %s" % [EconUi.num(gone), "tile" if gone == 1 else "tiles"]
			what = tiles if ids.is_empty() else what + ", " + tiles
		_put_tag(rect, "%s: %s" % [AreaStyle.ERASE_NAME, what], tk)
		return
	if tool == AreaStyle.DISTRICT:               # lane tower2: a red box = the sim will say no
		var tag := district_tag(r)
		if tag.ends_with("many"):
			col = AreaStyle.ERASE_COLOR
		preview.draw_rect(rect, Color(col, 0.24))
		_dashed(preview, rect, k, col)
		_put_tag(rect, tag, tk)
		return
	if AreaStyle.is_zone(tool):                  # lane own-levers: another player's tiles are washed red, and open sea
		var pl := _zone_plan(r)
		if pl.allowed == 0:
			col = AreaStyle.ERASE_COLOR
		preview.draw_rect(rect, Color(col, 0.34))
		var no: Dictionary = pl.refused if pl.sea.is_empty() else (pl.refused as Dictionary).merged(pl.sea)
		if pl.allowed > 0 and not no.is_empty():
			var sh := DistrictLayer.shape(no)
			var at: Vector2 = cv._tile_pos(sh.at.x, sh.at.y)
			for b: Rect2 in sh.rects:
				preview.draw_rect(Rect2(at + b.position * TPX, b.size * TPX), Color(AreaStyle.ERASE_COLOR, 0.6))
		_dashed(preview, rect, k, col)
		_put_tag(rect, ZoneTool.tag(main.sim, pl, tool), tk)
		return
	preview.draw_rect(rect, Color(col, 0.16))
	_dashed(preview, rect, k, col)
	var maxed: bool = w == Orders.AREA_MAX or h == Orders.AREA_MAX
	_put_tag(rect, "%s %d x %d%s" % [AreaStyle.name_of(tool), w, h, " (max)" if maxed else ""], tk)

## The box's tag, drawn where it can be read.
func _put_tag(rect: Rect2, text: String, tk: float) -> void:
	tag_rect = _tag_screen(rect, text, tk)
	var g := ceilf(tk)                           # the ink edge _tag draws round its box
	_tag(preview, _to_world(Vector2(tag_rect.position.x, tag_rect.end.y)) + Vector2(g, g), text, tk)

func _to_world(p: Vector2) -> Vector2:
	return main.camera.position + (p - main.screen_center()) / maxf(main.zoom, 0.01)

## The tag's screen rect, ink edge and all: over the box's top left corner (lane tower2: under the tool card when that
## corner is above it). Lane own-levers: the cards lie over the map, so where one would cover it ("Set a tax rate" at
## 1280x720) the tag goes to the nearest place clear of them all.
func _tag_screen(rect: Rect2, text: String, tk: float) -> Rect2:
	var z := maxf(main.zoom, 0.01)
	var g := ceilf(tk) * z
	var k := float(GameTheme.ui_scale)
	var view: Vector2 = main.screen_center() * 2.0
	var sz := Vector2(PixelFont.text_width(text) + 8.0, PixelFont.SIZE + 5.0) * g
	var corner: Vector2 = (rect.position - main.camera.position) * z + main.screen_center()
	var top := tools_rect().end.y + 3.0 * k
	var room := Rect2(5.0 * k, top, view.x - 10.0 * k, view.y - 5.0 * k - top)
	return Rect2(tag_spot(corner - Vector2(g, sz.y + g), sz, room, _tag_blocks(), 2.0 * k), sz)

## What lies over the map while a box is drawn, screen rects.
func _tag_blocks() -> Array:
	var out := _keep_outs()
	out.append(tools_rect())
	var hud = main.get("hud")
	if hud != null and hud.has_method("_goal_cards_rect"):
		out.append(hud._goal_cards_rect())
	var hc = main.get("hud_colony")
	if hc != null and hc.has_method("bottom_rects"):
		out.append_array(hc.bottom_rects())
		out.append(hc.menu_bar_rect())
	return out.filter(func(r: Rect2): return r.has_area())

## Top left for a tag of `sz` that wants to be at `want`: there when it is free, else the nearest place inside `room`
## beside, over or under a block, `gap` clear of all of them. No such place: as near `want` as `room` lets it.
static func tag_spot(want: Vector2, sz: Vector2, room: Rect2, blocks: Array, gap: float) -> Vector2:
	var last := (room.end - sz).max(room.position)
	var first := want.clamp(room.position, last)
	if _tag_free(Rect2(first, sz), blocks):
		return first
	var xs: Array[float] = [first.x]
	var ys: Array[float] = [first.y]
	for r: Rect2 in blocks:
		xs.append_array([r.position.x - gap - sz.x, r.end.x + gap])
		ys.append_array([r.position.y - gap - sz.y, r.end.y + gap])
	var best := first
	var best_d := INF
	for y in ys:
		for x in xs:
			var at := Vector2(x, y)
			var d := first.distance_squared_to(at)
			if d < best_d and at == at.clamp(room.position, last) and _tag_free(Rect2(at, sz), blocks):
				best = at
				best_d = d
	return best

static func _tag_free(box: Rect2, blocks: Array) -> bool:
	for r: Rect2 in blocks:
		if r.intersects(box):
			return false
	return true

## Dashed outline with an ink edge (as the selection layer's work areas).
static func _dashed(ci: CanvasItem, r: Rect2, k: float, col: Color) -> void:
	var dash := 6.0 * k
	var gap := 4.0 * k
	var th := 2.0 * k
	var sides := [[r.position, Vector2(1, 0), r.size.x], [r.position + Vector2(0, r.size.y - th), Vector2(1, 0), r.size.x],
		[r.position, Vector2(0, 1), r.size.y], [r.position + Vector2(r.size.x - th, 0), Vector2(0, 1), r.size.y]]
	for s in sides:
		var at: Vector2 = s[0]
		var dir: Vector2 = s[1]
		var length: float = s[2]
		var d := 0.0
		while d < length:
			var l := minf(dash, length - d)
			var rr := Rect2(at + dir * d, dir * l + Vector2(dir.y, dir.x) * th)
			ci.draw_rect(rr.grow(k), P.INK)
			ci.draw_rect(rr, col)
			d += dash + gap

## A parchment tag with ink text above a point.
static func _tag(ci: CanvasItem, at: Vector2, text: String, k: float) -> void:
	var s := int(ceil(k))
	var w := float(PixelFont.text_width(text) * s)
	var h := float(PixelFont.SIZE * s)
	var box := Rect2(at + Vector2(0, -h - 5.0 * s), Vector2(w + 6.0 * s, h + 3.0 * s))
	ci.draw_rect(box.grow(s), P.INK)
	ci.draw_rect(box, P.PARCHMENT[3])
	ci.draw_string(PixelFont.get_font(), box.position + Vector2(3.0 * s, 8.0 * s), text, HORIZONTAL_ALIGNMENT_LEFT, -1, PixelFont.SIZE * s, P.UI_TEXT)

# --- Card + frame ---------------------------------------------------------------------------------------------

func _build_ui() -> void:
	ui = CanvasLayer.new()
	ui.name = "CommandUI"
	ui.layer = 5
	ui.visible = false
	main.add_child(ui)
	var root := Control.new()
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var scaler := GameTheme.apply(root)
	scaler.rescaled.connect(func(_s): _layout())
	ui.add_child(root)
	frame = Control.new()                     # thin brass frame around the screen edge (drawn on resize only)
	frame.name = "Frame"
	frame.set_anchors_preset(Control.PRESET_FULL_RECT)
	frame.mouse_filter = Control.MOUSE_FILTER_IGNORE
	frame.draw.connect(_draw_frame)
	frame.resized.connect(frame.queue_redraw)
	root.add_child(frame)
	card = PanelContainer.new()
	card.theme_type_variation = &"GamePanel"
	card.mouse_filter = Control.MOUSE_FILTER_STOP     # clicks on the card never reach the world
	root.add_child(card)
	# One compact row (Owen comes here to SEE the map): "COMMAND" | Chop Z | Mine X | Gather F | Clear all K.
	# The how-to lives in the tooltips (card + buttons), not on screen.
	var row := HBoxContainer.new()
	GameTheme.set_sep(row, 3)
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	card.add_child(row)
	var title := Label.new()
	GameTheme.set_font(title, 1)
	title.text = "COMMAND"
	title.add_theme_color_override("font_color", GameTheme.TITLE_INK)   # look-lk5b #4: the readable title ink, by name
	_title = title
	title.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	title.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(title)
	crew_chip = Label.new()                   # lane cit-view: citizens on = only the crew take orders
	GameTheme.set_font(crew_chip, 1)
	crew_chip.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	crew_chip.add_theme_color_override("font_color", P.BRASS[0])   # QA 12-10: pale BRASS[3] was unreadable on the cream card
	crew_chip.mouse_filter = Control.MOUSE_FILTER_PASS
	crew_chip.tooltip_text = CREW_TIP
	crew_chip.visible = false
	row.add_child(crew_chip)
	var bar := ColorRect.new()                # brass divider
	bar.color = P.BRASS[1]
	bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	GameTheme.set_min(bar, Vector2(1, 0))
	row.add_child(bar)
	for i in AreaStyle.KINDS.size():
		var kind: String = AreaStyle.KINDS[i]
		var b := Button.new()
		b.theme_type_variation = &"GameButton"
		b.toggle_mode = true
		b.focus_mode = Control.FOCUS_NONE
		b.text = "%s %s" % [AreaStyle.name_of(kind), TOOL_KEY_NAMES[i]]
		_full_text[kind] = b.text
		_key_text[kind] = TOOL_KEY_NAMES[i]
		b.icon = AreaStyle.icon(kind)
		b.expand_icon = true                  # the icon fills the spare width set_min leaves for it
		b.alignment = HORIZONTAL_ALIGNMENT_LEFT
		# text + icon (~13) + gap (~3) + the 5 + 5 side margins _layout sets (art px)
		GameTheme.set_min(b, Vector2(PixelFont.text_width(b.text) + 26, 0))
		b.tooltip_text = "Mark %s areas (key %s): drag on the ground.\n%s again, right-click or Esc puts the tool away." % [
			AreaStyle.name_of(kind).to_lower(), TOOL_KEY_NAMES[i], TOOL_KEY_NAMES[i]]
		GameTheme.set_font(b, 1)
		b.pressed.connect(func(): _arm("" if tool == kind else kind))
		var strip := ColorRect.new()          # the kind's colour along the button's foot
		strip.color = AreaStyle.color(kind)
		strip.mouse_filter = Control.MOUSE_FILTER_IGNORE
		strip.set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
		b.add_child(strip)
		row.add_child(b)
		buttons[kind] = b
	_add_district_button(row)
	_add_zones_button(row)
	_add_erase_button(row)
	_add_cut_button(row)
	_add_words()
	_add_zone_row(root)
	_sync_tools()
	_layout()

## Lane tower2: "Tower district J" after the kinds, behind its own divider. Hidden until the tool exists.
func _add_district_button(row: HBoxContainer) -> void:
	_district_bar = ColorRect.new()
	_district_bar.color = P.BRASS[1]
	_district_bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_district_bar.visible = false
	GameTheme.set_min(_district_bar, Vector2(1, 0))
	row.add_child(_district_bar)
	var kind := AreaStyle.DISTRICT
	var b := Button.new()
	b.name = "DistrictButton"
	b.visible = false
	b.theme_type_variation = &"GameButton"
	b.toggle_mode = true
	b.focus_mode = Control.FOCUS_NONE
	b.text = "%s %s" % [AreaStyle.DISTRICT_NAME, DISTRICT_KEY_NAME]
	_full_text[kind] = b.text
	_key_text[kind] = DISTRICT_KEY_NAME
	b.icon = AreaStyle.icon(kind)
	b.expand_icon = true
	b.alignment = HORIZONTAL_ALIGNMENT_LEFT
	GameTheme.set_min(b, Vector2(PixelFont.text_width(b.text) + 26, 0))
	b.tooltip_text = "Paint a tower district (key %s): drag on the ground.\nOutside it, families and companies can take only homes to level 7.\nThe erase tool (%s) takes it away. %s again, right-click or Esc puts the tool away." % [
		DISTRICT_KEY_NAME, ERASE_KEY_NAME, DISTRICT_KEY_NAME]
	GameTheme.set_font(b, 1)
	b.pressed.connect(func(): _arm("" if tool == kind else kind))
	var strip := ColorRect.new()
	strip.color = AreaStyle.DISTRICT_COLOR
	strip.mouse_filter = Control.MOUSE_FILTER_IGNORE
	strip.set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
	b.add_child(strip)
	row.add_child(b)
	buttons[kind] = b

## Lane own-levers: "Zones" after the district button: picks the kind used last, or puts the tool away.
func _add_zones_button(row: HBoxContainer) -> void:
	var b := _zone_button(AreaStyle.ZONES, "Zones", P.BRASS[2], ZoneTool.TIP)
	b.name = "ZonesButton"
	b.visible = false
	_full_text[AreaStyle.ZONES] = b.text
	_key_text[AreaStyle.ZONES] = ""
	b.pressed.connect(func(): _arm("" if AreaStyle.is_zone(tool) else _zone_last))
	row.add_child(b)
	buttons[AreaStyle.ZONES] = b

## The row of kinds under the card.
func _add_zone_row(root: Control) -> void:
	zone_card = PanelContainer.new()
	zone_card.name = "ZoneRow"
	zone_card.theme_type_variation = &"GamePanel"
	zone_card.mouse_filter = Control.MOUSE_FILTER_STOP
	zone_card.visible = false
	root.add_child(zone_card)
	var row := HBoxContainer.new()
	GameTheme.set_sep(row, 3)
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	zone_card.add_child(row)
	for kind: String in AreaStyle.ZONE_KINDS:
		var b := _zone_button(kind, AreaStyle.name_of(kind), AreaStyle.color(kind), ZoneTool.tip(kind))
		b.name = kind
		b.pressed.connect(func(): _arm("" if tool == kind else kind))
		row.add_child(b)
		zone_buttons[kind] = b

func _zone_button(kind: String, text: String, foot: Color, tip: String) -> Button:
	var b := Button.new()
	b.theme_type_variation = &"GameButton"
	b.toggle_mode = true
	b.focus_mode = Control.FOCUS_NONE
	b.text = text
	b.icon = AreaStyle.icon(kind)
	b.expand_icon = true
	b.alignment = HORIZONTAL_ALIGNMENT_LEFT
	GameTheme.set_min(b, Vector2(PixelFont.text_width(text) + 26, 0))
	b.tooltip_text = tip
	GameTheme.set_font(b, 1)
	var strip := ColorRect.new()
	strip.color = foot
	strip.mouse_filter = Control.MOUSE_FILTER_IGNORE
	strip.set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
	b.add_child(strip)
	return b

## Lane qol-zones: "Erase C" after the kinds, behind a brass divider; red foot strip, red X icon.
func _add_erase_button(row: HBoxContainer) -> void:
	var bar := ColorRect.new()
	bar.color = P.BRASS[1]
	bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	GameTheme.set_min(bar, Vector2(1, 0))
	row.add_child(bar)
	var b := Button.new()
	b.name = "EraseButton"
	b.theme_type_variation = &"GameButton"
	b.toggle_mode = true
	b.focus_mode = Control.FOCUS_NONE
	b.text = "%s %s" % [AreaStyle.ERASE_NAME, ERASE_KEY_NAME]
	_full_text[AreaStyle.ERASE] = b.text
	_key_text[AreaStyle.ERASE] = ERASE_KEY_NAME
	b.icon = AreaStyle.icon(AreaStyle.ERASE)
	b.expand_icon = true
	b.alignment = HORIZONTAL_ALIGNMENT_LEFT
	GameTheme.set_min(b, Vector2(PixelFont.text_width(b.text) + 26, 0))
	b.tooltip_text = "Erase work areas (key %s): drag a box to remove every area it touches, or click one.\n%s again, right-click or Esc puts the tool away.\nOr right-click an area and press Delete." % [ERASE_KEY_NAME, ERASE_KEY_NAME]
	GameTheme.set_font(b, 1)
	b.pressed.connect(func(): _arm("" if tool == AreaStyle.ERASE else AreaStyle.ERASE))
	var strip := ColorRect.new()
	strip.color = AreaStyle.ERASE_COLOR
	strip.mouse_filter = Control.MOUSE_FILTER_IGNORE
	strip.set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
	b.add_child(strip)
	row.add_child(b)
	buttons[AreaStyle.ERASE] = b

## v0.2.4 wire: "Cut-away U" after Erase, behind a brass divider: a toggle for the cut-away view (every tall
## building drawn cut down so the streets between towers show). Sinks while the view is on.
func _add_cut_button(row: HBoxContainer) -> void:
	var bar := ColorRect.new()
	bar.color = P.BRASS[1]
	bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	GameTheme.set_min(bar, Vector2(1, 0))
	row.add_child(bar)
	var b := Button.new()
	b.name = "CutButton"
	b.theme_type_variation = &"GameButton"
	b.toggle_mode = true
	b.focus_mode = Control.FOCUS_NONE
	b.text = "Cut-away %s" % CUT_KEY_NAME
	_full_text[CUT] = b.text
	_key_text[CUT] = CUT_KEY_NAME
	b.alignment = HORIZONTAL_ALIGNMENT_LEFT
	GameTheme.set_min(b, Vector2(PixelFont.text_width(b.text) + 26, 0))
	b.tooltip_text = "Cut-away view (key %s): tall buildings are drawn cut down so the streets between them show.\n%s again turns it off." % [CUT_KEY_NAME, CUT_KEY_NAME]
	GameTheme.set_font(b, 1)
	b.pressed.connect(toggle_cut)
	var strip := ColorRect.new()
	strip.color = P.BRASS[2]
	strip.mouse_filter = Control.MOUSE_FILTER_IGNORE
	strip.set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
	b.add_child(strip)
	row.add_child(b)
	buttons[CUT] = b

## map-1222: the compact card said letters only. One short word under each ("Chop"; the first word of the full name).
func _add_words() -> void:
	for kind in buttons:
		var l := Label.new()
		l.name = "Word"
		l.theme_type_variation = &"HudLabel"      # light outlined text, as the button's own
		GameTheme.set_font(l, 1)
		l.text = String(_full_text[kind]).get_slice(" ", 0).get_slice("-", 0)
		l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		l.vertical_alignment = VERTICAL_ALIGNMENT_BOTTOM
		l.mouse_filter = Control.MOUSE_FILTER_IGNORE
		l.set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
		l.visible = false
		buttons[kind].add_child(l)                # after the strip: _layout reads child 0

## The word line of the compact card: shown, and room made for it under the key (absolute, so calling twice is safe).
func _sync_words() -> void:
	var k := GameTheme.ui_scale
	for kind in buttons:
		var b: Button = buttons[kind]
		var l: Label = b.get_node("Word")
		l.visible = _words
		l.offset_top = -(WORD_H + 5) * k
		l.offset_bottom = -3 * k
		for st: StringName in [&"normal", &"hover", &"pressed", &"hover_pressed", &"disabled"]:
			var s: StyleBox = b.get_theme_stylebox(st)
			if s != null and s.has_meta(&"foot"):
				s.content_margin_bottom = float(s.get_meta(&"foot")) + (WORD_H * k if _words else 0)

## The tall fade's cut-away (game/tall_fade.gd), or null before the world view exists.
func cut_fade():
	var cv = main.colony_view if main != null else null
	var lv = cv.levels_view if cv != null and "levels_view" in cv else null
	return lv.fade if lv != null else null

## U / the Cut-away button: the cut-away view on or off (view only; never a command).
func toggle_cut() -> void:
	var f = cut_fade()
	if f != null:
		f.toggle_cut()
	_sync_tools()

func _layout() -> void:
	if card == null:
		return
	var k := GameTheme.ui_scale
	# Compact: the theme's panel / button boxes with tighter content margins (re-made at each ui scale).
	for pc: PanelContainer in [card, zone_card]:
		pc.remove_theme_stylebox_override(&"panel")
		var psb: StyleBox = pc.get_theme_stylebox(&"panel")
		if psb != null:
			psb = psb.duplicate()
			psb.content_margin_top = 4 * k
			psb.content_margin_bottom = 4 * k
			psb.content_margin_left = 6 * k
			psb.content_margin_right = 6 * k
			pc.add_theme_stylebox_override(&"panel", psb)
	for b: Button in buttons.values() + zone_buttons.values():
		for st: StringName in [&"normal", &"hover", &"pressed", &"hover_pressed", &"disabled"]:
			b.remove_theme_stylebox_override(st)
			var s: StyleBox = b.get_theme_stylebox(st)
			if s != null:
				s = s.duplicate()
				s.content_margin_left = 5 * k
				s.content_margin_right = 5 * k
				s.set_meta(&"foot", s.content_margin_bottom)
				b.add_theme_stylebox_override(st, s)
		var strip: ColorRect = b.get_child(0)
		strip.offset_left = 4 * k
		strip.offset_right = -4 * k
		strip.offset_top = -3 * k
		strip.offset_bottom = -2 * k
	_place_sig = []
	_sync_words()
	_place_card()
	frame.queue_redraw()

## Screen rects the card keeps clear of. lane qol: the clock card (top left) grows a line with Surveying's
## coordinates and reaches the bar's left end at 720p / 1080p. QA 12-10: the STORAGE FULL banner (top centre),
## the minimap + open building panel (right column) and the Speed/Zoom badge under the minimap.
func _keep_outs() -> Array:
	var out: Array = []
	var hs = main.get("hud_survival")
	if hs != null:
		for n in ["_card", "banner"]:
			var c = hs.get(n)
			if c is Control and c.is_visible_in_tree():
				out.append(c.get_global_rect())
	var hc = main.get("hud_colony")
	if hc != null and small_window(card.get_viewport_rect().size.x):
		# phone-hud: on a phone there is no room beside the minimap, and the bar ended up under it. There the map and
		# the badge step out of the bar's way instead (main._small_window_spots), so the bar must not dodge them.
		if hc.panel.is_visible_in_tree():
			out.append(hc.panel.get_global_rect())
	elif hc != null:
		if hc.has_method("side_rects"):
			out.append_array(hc.side_rects())
		if hc.has_method("badge_rects"):
			out.append_array(hc.badge_rects())
	return out

## A phone's window, where the minimap gives way to the bars (smaller than 320 = a test window, which keeps its layout).
static func small_window(w: float) -> bool:
	return w >= 320.0 and w < 700.0

## Top of the card's first line: under the resource bar (top centre), else the screen edge.
func _first_top() -> float:
	var k := float(GameTheme.ui_scale)
	var top := 6.0 * k
	var bar = main.hud_colony.get("_res_bar") if main.get("hud_colony") != null else null
	if bar is Control and bar.is_visible_in_tree():
		top = maxf(top, bar.get_global_rect().end.y + 3.0 * k)
	return top

## Everything the placement reads, cheap enough to compare each frame the card shows.
func _place_inputs() -> Array:
	return [card.get_viewport_rect().size, _first_top(), _keep_outs(), crew_chip.visible if crew_chip != null else false,
		_crew_n, district_open, zones_open, AreaStyle.is_zone(tool), GameTheme.ui_scale]

## Full names on the first line where they fit (nearest the centre), else icon + key there, else one line lower
## (under whatever cut the line), up to 4 lines; the last resort is the compact card at the centre of line one.
func _place_card() -> void:
	if card == null:
		return
	var k := float(GameTheme.ui_scale)
	var view := card.get_viewport_rect().size
	var gap := 3.0 * k
	var blocks := _keep_outs()
	var top := _first_top()
	for line in 4:
		for compact in [false, true]:
			_set_compact(compact)
			var x := _free_x(blocks, top, card.size, view.x, 6.0 * k, gap)
			if x >= 0.0:
				_put_card(Vector2(x, top))
				return
		var next := top
		for r: Rect2 in blocks:
			if r.size.x > 0.0 and r.size.y > 0.0 and r.position.y < top + card.size.y + gap and r.end.y + gap > top:
				next = maxf(next, r.end.y + gap)
		if next <= top or next + card.size.y > view.y * 0.5:
			break
		top = next
	_set_compact(true)
	var at := Vector2(maxf(0.0, (view.x - card.size.x) * 0.5), _first_top())
	var hs = main.get("hud_survival")
	var bn = hs.get("banner") if hs != null else null
	if bn is Control and bn.is_visible_in_tree():   # lane polish: even the last resort never sits on the STORAGE FULL banner
		var r: Rect2 = bn.get_global_rect()
		if Rect2(at, card.size).intersects(r.grow(gap)):
			at.y = r.end.y + gap
	_put_card(at)

## Left x of a `size` card on the line at `top`, in the free stretch nearest the screen centre; -1 when none fits.
static func _free_x(blocks: Array, top: float, size: Vector2, view_w: float, margin: float, gap: float) -> float:
	var cut: Array = []
	for r: Rect2 in blocks:
		if r.size.x > 0.0 and r.size.y > 0.0 and r.position.y < top + size.y + gap and r.end.y + gap > top:
			cut.append(Vector2(r.position.x - gap, r.end.x + gap))
	cut.sort_custom(func(a: Vector2, b: Vector2) -> bool: return a.x < b.x)
	cut.append(Vector2(view_w - margin, view_w - margin))
	var want := (view_w - size.x) * 0.5
	var best := -1.0
	var best_d := INF
	var from := margin
	for c: Vector2 in cut:
		var to := minf(c.x, view_w - margin)
		if to - from >= size.x:
			var x := clampf(want, from, to - size.x)
			if absf(x - want) < best_d:
				best_d = absf(x - want)
				best = x
		from = maxf(from, c.y)
	return best

## Full names ("Chop Z") or icon + key ("Z"; the name is in the button's tooltip). The card is re-sized either way.
func _set_compact(on: bool) -> void:
	var words := on and card.get_viewport_rect().size.x >= WORDS_MIN_W * GameTheme.ui_scale
	if on != _compact or words != _words:
		_compact = on
		_words = words
		if _title != null:
			_title.visible = not on
		for kind in buttons:
			var b: Button = buttons[kind]
			b.text = String(_key_text.get(kind, "")) if on else String(_full_text.get(kind, b.text))
			var w := PixelFont.text_width(b.text) + 26
			if words:
				w = maxi(w, PixelFont.text_width(b.get_node("Word").text) + 12)
			GameTheme.set_min(b, Vector2(w, 0))
		_sync_words()
	card.reset_size()

## Ui-follow item 8: the size is read BEFORE the offsets move. Setting offset_left / offset_top first resizes the
## card (its old right / bottom edges stay put), so reading card.size after them stretched a card that moved up
## or left to its old corner: 182 px tall at 1280 (it sat under the STORAGE FULL banner, then the banner went).
func _put_card(at: Vector2) -> void:
	var sz := card.get_combined_minimum_size()
	var par := card.get_parent() as Control
	var o := at - par.get_global_rect().position if par != null else at
	card.set_anchors_preset(Control.PRESET_TOP_LEFT)
	card.offset_left = o.x
	card.offset_top = o.y
	card.offset_right = o.x + sz.x
	card.offset_bottom = o.y + sz.y
	_place_zone_row()

## Lane own-levers: the row of kinds sits under the card, clear of what the card is clear of; shown with a zone tool.
func _place_zone_row() -> void:
	if zone_card == null:
		return
	zone_card.visible = AreaStyle.is_zone(tool)
	if not zone_card.visible:
		return
	var k := float(GameTheme.ui_scale)
	var gap := 3.0 * k
	var view := card.get_viewport_rect().size
	var sz := zone_card.get_combined_minimum_size()
	var blocks := _keep_outs()
	var first := card.get_global_rect().end.y + gap
	var at := Vector2(maxf(0.0, (view.x - sz.x) * 0.5), first)
	for line in 4:
		var top := first + line * (sz.y + gap)
		var x := _free_x(blocks, top, sz, view.x, 6.0 * k, gap)
		if x >= 0.0:
			at = Vector2(x, top)
			break
	var par := zone_card.get_parent() as Control
	var o := at - par.get_global_rect().position
	zone_card.set_anchors_preset(Control.PRESET_TOP_LEFT)
	zone_card.offset_left = o.x
	zone_card.offset_top = o.y
	zone_card.offset_right = o.x + sz.x
	zone_card.offset_bottom = o.y + sz.y

## Lane own-levers: the card and, while it shows, the row of kinds: what everything else keeps clear of.
## Not named card_rect: ui/hud.gd finds the clock card (ui/survival_hud.gd) among its siblings by that name.
func tools_rect() -> Rect2:
	var r := card.get_global_rect()
	return r.merge(zone_card.get_global_rect()) if zone_card != null and zone_card.visible else r

func _draw_frame() -> void:
	var k := float(GameTheme.ui_scale)
	var r := Rect2(Vector2.ZERO, frame.size)
	frame.draw_rect(r.grow(-0.5 * k), P.INK, false, k)
	frame.draw_rect(r.grow(-2.0 * k), P.BRASS[2], false, 2.0 * k)
	frame.draw_rect(r.grow(-3.5 * k), Color(P.INK, 0.6), false, k)
	var c := 7.0 * k                          # brass corner plates
	for p in [r.position, Vector2(r.end.x - c, 0), Vector2(0, r.end.y - c), r.end - Vector2(c, c)]:
		frame.draw_rect(Rect2(p, Vector2(c, c)), P.INK)
		frame.draw_rect(Rect2(p + Vector2(k, k), Vector2(c - 2 * k, c - 2 * k)), P.BRASS[3])

## The armed tool's button sinks; the card's tooltip says what a drag does now.
func _sync_tools() -> void:
	for kind in buttons:
		buttons[kind].set_pressed_no_signal(kind == tool)
	if buttons.has(AreaStyle.ZONES):             # lane own-levers
		buttons[AreaStyle.ZONES].set_pressed_no_signal(AreaStyle.is_zone(tool))
	for kind in zone_buttons:
		zone_buttons[kind].set_pressed_no_signal(kind == tool)
	for zl in zone_layers:
		zl.show_layer(active and AreaStyle.is_zone(tool))
	if zone_card != null and zone_card.visible != AreaStyle.is_zone(tool):
		_place_zone_row()
	if buttons.has(CUT):                         # v0.2.4 wire: the cut-away toggle shows the view's state
		var f = cut_fade()
		buttons[CUT].set_pressed_no_signal(f != null and f.cut_on)
	var text := HINT_IDLE if tool == "" else HINT_TOOL % [AreaStyle.name_of(tool), TOOL_KEY_NAMES[maxi(0, AreaStyle.KINDS.find(tool))]]
	if tool == AreaStyle.ERASE:                  # lane qol-zones
		text = HINT_ERASE_D if district_open else HINT_ERASE
	elif tool == AreaStyle.DISTRICT:             # lane tower2
		text = HINT_DISTRICT
	elif AreaStyle.is_zone(tool):                # lane own-levers
		text = HINT_ZONE % ZoneTool.drag_words(tool)
	elif tool == "" and district_open:
		text = text.replace("  C: erase", "  J: tower district  C: erase")
	if district != null:                         # the tint is up only while a tool that changes it is held
		district.show_layer(active and tool in [AreaStyle.DISTRICT, AreaStyle.ERASE])
	if text != _hint_text and card != null:
		_hint_text = text
		card.tooltip_text = text.replace("  ", "\n")

## Card + frame only while on and the world is on screen (not the map, title or F1).
## MP-VIEW: MY orders / colony in a shared world (between steps sim.orders / sim.colony are player 0's); single
## player returns the sim's own fields, exactly as before.
func my_orders():
	if main == null or main.sim == null:
		return null
	return MeView.orders(main.sim, me) if MeView.is_mp(main.sim) else main.sim.orders

func my_colony():
	if main == null or main.sim == null:
		return null
	return MeView.colony(main.sim, me) if MeView.is_mp(main.sim) else main.sim.colony

## MP only: my crew count (ViewApi.crew_count reads sim.colony, player 0's between steps). -1 = citizens off.
func _my_crew() -> int:
	var c = my_colony()
	var cz = c.get("cit") if c != null else null
	return cz.crew_ids().size() if cz != null else -1

## Lane space2: the work tools need colonists. A player with no colony keeps the camera and the cut-away view only.
func _set_work(on: bool) -> void:
	_work = on
	if not on:
		_arm("")
	for kind in buttons:
		if kind != CUT:
			(buttons[kind] as Control).visible = on
	for kind in [AreaStyle.ERASE, CUT]:        # and the dividers before these two (the first one, after the title, stays)
		var b: Control = buttons[kind]
		(b.get_parent().get_child(b.get_index() - 1) as Control).visible = on
	card.tooltip_text = _hint_text.replace("  ", "\n") if on else ""
	_place_sig = []

func _sync_ui() -> void:
	var show: bool = active and not main.map_view.visible and not main.title.visible and not main.hud_hidden
	if ui.visible != show:
		ui.visible = show
	if show and crew_chip != null:            # lane cit-view: the crew count (changes rarely: set on change only)
		var n: int = _my_crew() if MeView.is_mp(main.sim) else (ViewApi.crew_count(main.sim) if ViewApi.on(main.sim) else -1)
		if n != _crew_n:
			_crew_n = n
			crew_chip.visible = n >= 0
			crew_chip.text = "CREW %d" % maxi(n, 0)
	if show and card != null and _work != (my_colony() != null):
		_set_work(not _work)
	if show and card != null:                 # QA 12-10: re-place when the banner, minimap, panel or window moved
		var sig := _place_inputs()
		if sig != _place_sig:
			_place_sig = sig
			_place_card()
