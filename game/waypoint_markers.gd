extends CanvasLayer
## In-world waypoint markers (lane mapfog; DESIGN "Waypoints", Minecraft waypoint-mod style). Screen
## space, between the world (night overlay = 1) and the HUD (5+). Per visible waypoint: on screen = a
## pixel-art pin in its colour with the name and the distance ("128 t"); off screen = pinned to the
## screen edge with an arrow pointing the way and the distance, clear of the resource bar, the hotbar
## and the minimap. Offsets use Explore.wp_offset (shortest way round the wrap).
## Perf: redraws only when the hero/camera, zoom, explore.version, the view size or the HUD layout
## changed; pin textures are built once per colour; label widths are cached per waypoint.

const Defs = preload("res://sim/defs.gd")
const Explore = preload("res://sim/explore.gd")
const GameTheme = preload("res://ui/game_theme.gd")
const PixelFont = preload("res://ui/theme/pixel_font.gd")
const P = preload("res://game/art/palette.gd")
const MeView = preload("res://game/me_view.gd")

## The pin, art px (tip = bottom centre). '#' ink, h highlight, c colour, d shade, w light dot.
const PIN := ["..#####..", ".#hhccc#.", "#hhccccd#", "#hcwwccd#", "#hcwwccd#", "#hccccdd#",
	".#ccccd#.", ".#cccdd#.", "..#cdd#..", "...#d#...", "....#...."]
## lane qol-wp: the Home / Capital marker (auto "home"), same size and tip: a house on a post, roof in its
## colour, k = door.
const HOUSE := ["....#....", "...#c#...", "..#hcc#..", ".#hcccd#.", "#hcccccd#", "#########", ".#wwwww#.",
	".#wwkww#.", ".#wwkww#.", ".#######.", "....#...."]
const PIN_W := 9
const PIN_H := 11
const EDGE_ART := 8.0         # pinned markers: art px between the pin and the safe-area edge (room for the arrow)
const NEAR_TILES := 4.0       # closer than this I am there: no name and no distance, and no pin on my own home
const NAME_COL := Color(1.0, 0.96, 0.88)
const DIST_COL := Color(0.9, 0.86, 0.78)
const PANELS_BELOW := 1024.0  # phone-tables: in a window narrower than this, names keep off the panels at the side

var main                      # game/main.gd
var me := 0                   # MP-VIEW: my pid (main._push_me): my waypoints in a shared world
var canvas: Control
var redraws := 0              # how often the layer actually drew (needs a renderer)
var dry := false              # nits-2b, tests: places everything (mark_rects), draws nothing (the engine only draws in a frame)
var requests := 0             # how often _process asked for a redraw (tests: unchanged state = no request)

static var _pins := {}        # colour index -> ImageTexture

# Last drawn state (redraw only when one of these changed).
var _k_hero := Vector2(INF, INF)
var _k_cam := Vector2(INF, INF)  # lane fs-int (e): the camera centre, world px (Build/command mode pan it off the hero)
var _k_zoom := -1.0
var _k_ver := -1
var _k_view := Vector2.ZERO
var _k_safe := Rect2()
var _k_mm := Rect2()
var _k_goals := Rect2()       # nits-1224: the goal cards' column
var _k_panels: Array = []     # phone-tables: panel_rects()
var _k_scale := 0
var _label_w := {}            # waypoint id -> [name, width px, font size]
var _dist_s := {}             # waypoint id -> [int distance, "128 t", width px, font size]
var _taken: Array[Rect2] = []  # label boxes drawn this redraw (de-clutter; reused)
var _marks: Array[Rect2] = []  # lane letters-int: pins + their labels drawn this redraw, screen px (hero name plates step aside)
var _pin_s := {}              # waypoint id -> [int distance, name, "Lake  328 tiles", width px, font size] (pinned)
# Lane fs-fix-ui (play-1216b "Last knocked out / N t"): the knock-out pin's life in the world (view state, not sim).
const KO_SHOW_TICKS := Defs.DAY_TICKS       # shown for one game day after the knock-out
const KO_TOWN_TILES := Defs.SAFE_RADIUS + 8 # never inside the town (it floated over the roofs; you wake up there)
var _ko_at := Vector2i(-1, -1)              # the spot last seen, the sim it belongs to and the tick it was first seen
var _ko_sid := 0
var _ko_t0 := 0
var _k_ko := false

func _init() -> void:
	layer = 2
	canvas = Control.new()
	canvas.name = "WaypointMarkers"
	canvas.mouse_filter = Control.MOUSE_FILTER_IGNORE
	canvas.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	canvas.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	canvas.draw.connect(_draw_markers)
	add_child(canvas)

## Off-screen test + edge pin for one waypoint. hero_screen: the hero on screen (px); hero_tile: the
## hero in tiles (float, any lap); ppt: screen px per tile. Pinned markers sit `margin` px inside the view.
static func layout(hero_screen: Vector2, hero_tile: Vector2, wp: Dictionary, ppt: float, view_size: Vector2, margin: float) -> Dictionary:
	return layout_in(hero_screen, hero_tile, wp, ppt, Rect2(Vector2(margin, margin), view_size - Vector2(margin, margin) * 2.0))

## layout() against any safe rectangle (screen px): inside it = on screen, else pinned to its edge.
static func layout_in(hero_screen: Vector2, hero_tile: Vector2, wp: Dictionary, ppt: float, safe: Rect2) -> Dictionary:
	if safe.size.x < 0.0 or safe.size.y < 0.0:   # lane qol: a view smaller than the margins (the 64 px headless
		safe = Rect2(safe.get_center(), Vector2.ZERO)   # test viewport, now that every game has a Home marker): pin
	var off := Explore.wp_offset(hero_tile.x, hero_tile.y, wp)
	var dist := off.length()
	var dir := off / dist if dist > 0.0001 else Vector2.UP
	var pos := hero_screen + off * ppt
	if safe.has_point(pos):
		return {"pos": pos, "pinned": false, "dir": dir, "dist": dist}
	var o := Vector2(clampf(hero_screen.x, safe.position.x, safe.end.x), clampf(hero_screen.y, safe.position.y, safe.end.y))
	var t := INF
	if dir.x > 0.0001:
		t = minf(t, (safe.end.x - o.x) / dir.x)
	elif dir.x < -0.0001:
		t = minf(t, (safe.position.x - o.x) / dir.x)
	if dir.y > 0.0001:
		t = minf(t, (safe.end.y - o.y) / dir.y)
	elif dir.y < -0.0001:
		t = minf(t, (safe.position.y - o.y) / dir.y)
	if t == INF:
		t = 0.0
	var p := o + dir * maxf(t, 0.0)
	p = Vector2(clampf(p.x, safe.position.x, safe.end.x), clampf(p.y, safe.position.y, safe.end.y))
	return {"pos": p, "pinned": true, "dir": dir, "dist": dist}

## lane fs-int (e): the world px at the screen centre (any lap): the camera, which Build mode and command
## mode move off the hero. Without a camera (bare tests) the hero.
static func view_px(m) -> Vector2:
	var cam = m.get("camera") if m != null else null
	var ch = m.get("chunks") if m != null else null
	if cam == null or ch == null:
		return m.render_px
	return (cam as Camera2D).position + Vector2(ch.origin_x, ch.origin_y)

func _process(_delta: float) -> void:
	var show := _should_show()
	if canvas.visible != show:
		canvas.visible = show
		if show:
			_k_ver = -1       # force one redraw on the way back
	if not show:
		return
	var s = main.sim
	var hero: Vector2 = main.render_px
	var cam := view_px(main)
	var z: float = main.zoom
	var view := canvas.get_viewport_rect().size
	var ver: int = _ex(s).version
	var ko := _ko_live(s)
	var safe := _safe_rect(view)
	var mm := _minimap_rect()
	var goals := _goals_rect()
	var panels := panel_rects()
	if hero == _k_hero and cam == _k_cam and z == _k_zoom and ver == _k_ver and view == _k_view and safe == _k_safe and mm == _k_mm and goals == _k_goals and panels == _k_panels \
			and GameTheme.ui_scale == _k_scale and ko == _k_ko:
		return
	_k_ko = ko
	_k_hero = hero
	_k_cam = cam
	_k_zoom = z
	_k_ver = ver
	_k_view = view
	_k_safe = safe
	_k_mm = mm
	_k_goals = goals
	_k_panels = panels
	_k_scale = GameTheme.ui_scale
	requests += 1
	canvas.queue_redraw()

## Pure rule: the knock-out pin at `at` (first seen at tick t0) shows in the world at `tick`, with the home at `home`.
static func ko_shows(at: Vector2i, home: Vector2i, t0: int, tick: int) -> bool:
	return tick - t0 < KO_SHOW_TICKS and Defs.tile_dist(at, home) > KO_TOWN_TILES

## This frame: does MY "Last knocked out" pin show in the world? (Remembers when this view first saw it at its spot;
## a load counts from then.) No pin = false.
func _ko_live(s) -> bool:
	for wp in _ex(s).waypoints:
		if wp.auto != "ko" or wp.hidden:
			continue
		var at := Vector2i(int(wp.x), int(wp.y))
		var sid: int = s.get_instance_id()
		if at != _ko_at or sid != _ko_sid:
			_ko_at = at
			_ko_sid = sid
			_ko_t0 = int(s.tick)
		var c = MeView.colony(s, me) if MeView.is_mp(s) else s.colony
		var home: Vector2i = c.home if c != null else Vector2i(-100000, -100000)   # no colony: no home to be near
		return ko_shows(at, home, _ko_t0, int(s.tick))
	return false

func _should_show() -> bool:
	if main == null or main.sim == null or main.sim.get("explore") == null:
		return false
	if not main.playing or main.title.visible or main.map_view.visible or main.hud_hidden:
		return false
	var space = main.get("space_ui")
	if space != null and (space.view.riding() or space.flight.covers()):
		return false                      # a ship of mine starts or lands, or I see the sky: no pin stands before it
	return not main.hud.menu_open()

## The view minus the resource bar (top) and the hotbar / pack bar (bottom), inset EDGE_ART art px.
func _safe_rect(view: Vector2) -> Rect2:
	var top := 0.0
	var bottom := view.y
	var hc = main.hud_colony
	if hc != null and hc.visible:
		var rb = hc.get("_res_bar")
		if rb is Control and rb.is_visible_in_tree():
			top = maxf(top, (rb as Control).get_global_rect().end.y)
		var card = main.hud_survival.get("_card") if main.hud_survival != null else null
		if card is Control and card.is_visible_in_tree():
			top = maxf(top, (card as Control).get_global_rect().end.y)
		var crew := crew_rect()
		if crew.has_area() and crew.end.y < view.y * 0.5:
			top = maxf(top, crew.end.y)
		var hp = main.hud_survival.get("hp_bar") if main.hud_survival != null else null
		if hp is Control and hp.is_visible_in_tree():
			bottom = minf(bottom, (hp as Control).get_global_rect().position.y)
		for n in ["_hotbar_col", "hotbar_box", "pack_box"]:
			var c = hc.get(n)
			if c is Control and c.is_visible_in_tree():
				bottom = minf(bottom, (c as Control).get_global_rect().position.y)
		var rs := recent_rect()
		if rs.has_area():
			bottom = minf(bottom, rs.position.y)
	var e := PIN_H * 0.5 * pin_scale() + GameTheme.px(EDGE_ART)
	var r := Rect2(e, top + e, view.x - 2.0 * e, bottom - top - 2.0 * e)
	if r.size.y < view.y * 0.25:                    # a HUD that eats the screen: fall back to the plain edge
		r = Rect2(e, e, view.x - 2.0 * e, view.y - 2.0 * e)
	return r

## The menu bar's recent-buildings strip (ui/menu_bar.gd recent_box: on the bar's row, left of it; 1 or 2 rows,
## so it can stand taller than the bar), read live while it shows, else an empty rect.
func recent_rect() -> Rect2:
	var hc = main.hud_colony
	var mb = hc.get("menu_bar") if hc != null else null
	var rb = mb.get("recent_box") if mb != null else null
	if rb is Control and (rb as Control).is_visible_in_tree():
		return (rb as Control).get_global_rect()
	return Rect2()

## nits-3: the crew bar of command mode (game/command_mode.gd card). In a narrow window it stands on a line of its own
## under the clock card, where it lay over a pin's name.
func crew_rect() -> Rect2:
	var cm = main.get("command")
	var card = cm.get("card") if cm != null else null
	if card is Control and (card as Control).is_visible_in_tree():
		return (card as Control).get_global_rect()
	return Rect2()

func _minimap_rect() -> Rect2:
	var mm = main.minimap
	if mm is Control and (mm as Control).is_visible_in_tree():
		return (mm as Control).get_global_rect()
	return Rect2()

## nits-1224: the goal cards' column (ui/goal_cards.gd, main's child) while it shows.
func _goals_rect() -> Rect2:
	var gc = main.get_node_or_null(^"GoalCards") if main is Node else null
	return gc.placed if gc != null else Rect2()

## phone-tables: the panels at the side of a narrow window (the open building, the minimap), screen px. Their edge cut the
## names under them ("Hom"). None in a wide window.
func panel_rects() -> Array:
	var hc = main.hud_colony if main != null else null
	if hc == null or canvas.get_viewport_rect().size.x >= PANELS_BELOW:
		return []
	return hc.side_rects()

func _on_panel(box: Rect2) -> bool:
	for r: Rect2 in _k_panels:
		if r.intersects(box):
			return true
	return false

## An edge pin at `p` inside `pad` (a card with room for the pin and its words round it): the nearest point of the pad's
## edge that is still in `safe` and off `other`; none = `p`.
static func off_card(p: Vector2, pad: Rect2, safe: Rect2, other: Rect2) -> Vector2:
	if not pad.has_point(p):
		return p
	var best := p
	var best_d := INF
	for q: Vector2 in [Vector2(p.x, pad.end.y), Vector2(pad.end.x, p.y), Vector2(pad.position.x, p.y), Vector2(p.x, pad.position.y)]:
		if q != q.clamp(safe.position, safe.end) or other.has_point(q):
			continue
		if p.distance_to(q) < best_d:
			best_d = p.distance_to(q)
			best = q
	return best

func _draw_markers() -> void:
	var s = main.sim
	if s == null:
		return
	redraws += 1
	var k := GameTheme.ui_scale
	var sc := float(k)
	var font := PixelFont.get_font_outlined()
	var fs := PixelFont.size_for(k, 1)
	var hero_screen: Vector2 = _k_view * 0.5        # the screen centre = the camera (the hero unless panned)
	var hero_tile: Vector2 = _k_hero / float(Defs.TILE_PX)
	var cam_tile: Vector2 = _k_cam / float(Defs.TILE_PX)
	var ppt := float(Defs.TILE_PX) * _k_zoom
	var ps := pin_scale()
	var pin_r := Vector2(PIN_W, PIN_H) * ps * 0.5
	var mm_pad := _k_mm.grow(pin_r.y + sc * 4.0) if _k_mm.size != Vector2.ZERO else Rect2()
	_taken.clear()
	_marks.clear()
	if _k_mm.size != Vector2.ZERO:
		_taken.append(_k_mm)          # labels never hide under the minimap
	if _k_goals.has_area():
		_taken.append(_k_goals)       # nor under the goal cards ("...pital 80 tiles" stuck out of one)
	for r: Rect2 in _k_panels:
		_taken.append(r)
	# nits-2: a pin's tip can be on screen while its head is under the bar across the top: that one is drawn as an edge
	# pin, whole under the bar. No label goes up there either.
	var top_y := bar_end(_k_safe)
	if top_y > 0.0:
		_taken.append(Rect2(0.0, 0.0, _k_view.x, top_y))
	for wp in _ex(s).waypoints:
		if wp.hidden or (wp.auto == "ko" and not _k_ko):
			continue
		# lane fs-int (e): placed from the camera (Build mode's free camera pans off the hero: the pins stayed
		# hero-relative, "Home" sat over empty land 60 tiles from town); the distance stays the hero's walk.
		var lay := layout_in(hero_screen, cam_tile, wp, ppt, _k_safe)
		if cam_tile != hero_tile:
			lay.dist = Explore.wp_offset(hero_tile.x, hero_tile.y, wp).length()
		var p: Vector2 = lay.pos
		lay.pinned = lay.pinned or pin_box(lay).position.y < top_y + sc
		var tex := _pin_tex(int(wp.color), wp.auto == "home")
		var id: int = wp.id
		if not lay.pinned:
			if wp.auto == "home" and float(lay.dist) < NEAR_TILES:
				continue                  # he is home: the pin would only hide what stands there
			var dist := _dist_label(id, roundi(float(lay.dist)), font, fs)
			# Pin with its tip on the tile centre; name above, distance below the tip.
			var tl := pin_box(lay).position
			if not dry:
				canvas.draw_rect(Rect2((p + Vector2(-2.5 * ps, -0.5 * ps)).round(), Vector2(5 * ps, ps * 1.5)), Color(P.INK, 0.45))
				canvas.draw_texture_rect(tex, Rect2(tl, Vector2(PIN_W, PIN_H) * ps), false)
			if float(lay.dist) < NEAR_TILES:
				_marks.append(Rect2(tl, Vector2(PIN_W, PIN_H) * ps))
				continue
			var nw := _name_width(id, String(wp.name), font, fs)
			# lane polish (10c): the name and the distance never print over an earlier marker's ("QA camp" sat on
			# "Home" at 0.5x): the usual spot (name above the pin, distance under its tip), else right of the pin,
			# else left of it; all taken = the first of them that is not under the bar across the top.
			var side := PIN_W * ps * 0.5 + 2.0 * sc
			var dw := float(dist[2])
			var nb := _free_box([Vector2(p.x, tl.y - 3.0 * sc), Vector2(p.x + side + nw * 0.5, tl.y + fs),
				Vector2(p.x - side - nw * 0.5, tl.y + fs)], nw, fs)
			var db := _free_box([Vector2(p.x, p.y + fs + sc), Vector2(p.x + side + dw * 0.5, p.y),
				Vector2(p.x - side - dw * 0.5, p.y)], dw, fs)
			_marks.append(Rect2(tl, Vector2(PIN_W, PIN_H) * ps))
			if nb.has_area():
				_marks.append(nb)
				if not dry:
					canvas.draw_string(font, Vector2(nb.position.x, nb.end.y), String(wp.name), HORIZONTAL_ALIGNMENT_LEFT, -1, fs, NAME_COL)
			if db.has_area():
				_marks.append(db)
				if not dry:
					canvas.draw_string(font, Vector2(db.position.x, db.end.y), String(dist[1]), HORIZONTAL_ALIGNMENT_LEFT, -1, fs, DIST_COL)
			continue
		# Pinned: keep clear of the minimap, then pin + arrow pointing the way + the distance.
		if mm_pad.has_point(p):
			if absf(p.x - _k_safe.end.x) < absf(p.y - _k_safe.position.y):
				p.y = mm_pad.end.y
			else:
				p.x = mm_pad.position.x
		var lab := _pin_label(id, roundi(float(lay.dist)), String(wp.name), font, fs)
		if _k_goals.has_area():
			var gx := maxf(pin_r.y, float(lab[3]) * 0.5) + 4.0 * sc
			var gy := pin_r.y * 1.25 + fs + 6.0 * sc
			p = off_card(p, _k_goals.grow_individual(gx, gy, gx, gy), _k_safe, mm_pad)
		for r: Rect2 in _k_panels:
			if r != _k_mm:                # the minimap has its own rule above
				var g := pin_r + Vector2(4.0, 4.0) * sc
				p = off_card(p, r.grow_individual(g.x, g.y, g.x, g.y), _k_safe, mm_pad)
		var c := (p - Vector2(0, pin_r.y * 0.25)).round()
		var dir: Vector2 = lay.dir
		var ext := absf(dir.x) * pin_r.x + absf(dir.y) * pin_r.y
		if not dry:
			_arrow(c + dir * (ext + 2.0 * sc), dir, sc, Color(Explore.wp_color_hex(int(wp.color))))
			canvas.draw_texture_rect(tex, Rect2(c - pin_r, pin_r * 2.0), false)
		var below := c + Vector2(0, pin_r.y + fs + sc)
		# Labels of pins close together: try below, then above the pin, else the distance only.
		var above := c - Vector2(0, pin_r.y + 3.0 * sc)
		var spots := [above, below] if dir.y > 0.5 else [below, above]
		var txt := String(lab[2])
		var w := float(lab[3])
		var at := Rect2()
		for sp in spots:
			var box := _label_box(sp, w, fs)
			if not _overlaps(box):
				at = box
				break
		if not at.has_area():
			var dl := _dist_label(id, roundi(float(lay.dist)), font, fs)
			txt = String(dl[1])
			if not _k_panels.is_empty():      # beside the pin too, before a panel or the bar across the top would cut it
				var off := Vector2(pin_r.x + 2.0 * sc + float(dl[2]) * 0.5, 0.0)
				var mid := c + Vector2(0, fs * 0.5)
				spots.append_array([mid - off, mid + off])
			for sp in spots:
				var box := _label_box(sp, float(dl[2]), fs)
				# phone-hud: nor over another pin's words (several pins at one end printed their distances on each other)
				if _k_panels.is_empty() or (box.position.y >= top_y and not _on_panel(box) and not _overlaps(box) and not box.intersects(Rect2(c - pin_r, pin_r * 2.0))):
					at = box
					break
		_marks.append(Rect2(c - pin_r, pin_r * 2.0))
		if not at.has_area():             # only beside a panel is there no room at all: the pin says the way alone
			continue
		_taken.append(at)
		_marks.append(at)
		if not dry:
			canvas.draw_string(font, Vector2(at.position.x, at.position.y + fs), txt, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, DIST_COL)

## The bottom of what stands across the top of the screen (the resource bar, the clock card): _safe_rect's edge without
## its room for a pin.
static func bar_end(safe: Rect2) -> float:
	return safe.position.y - PIN_H * 0.5 * pin_scale() - GameTheme.px(EDGE_ART)

## Where the pin of layout_in's answer `lay` is drawn, screen px: its tip on the spot, or, as an edge pin, round it.
static func pin_box(lay: Dictionary) -> Rect2:
	var sz := Vector2(PIN_W, PIN_H) * pin_scale()
	var p: Vector2 = lay.pos
	return Rect2((p - Vector2(0, sz.y * 0.125)).round() - sz * 0.5 if lay.pinned else (p - Vector2(sz.x * 0.5, sz.y)).round(), sz)

## Lane letters-int: the pins and labels on screen now (screen px), for colony_view's hero name plates to keep off
## ("Sam" printed over Home's "2 t" when Sam stood on the Home pin). Empty while the markers are hidden.
func mark_rects() -> Array[Rect2]:
	if canvas == null or not canvas.visible:
		var none: Array[Rect2] = []
		return none
	return _marks

## A label's box (baseline point `base`, centred, kept on screen); position = its top-left.
## Lane fs-fix-ui: kept inside the safe area's left/right edges (the window frame cut "55 t" at 1280) and above the
## bottom edge (cut at 720).
func _label_box(base: Vector2, w: float, fs: int) -> Rect2:
	var lo := maxf(2.0, _k_safe.position.x)
	var hi := minf(_k_view.x - 2.0, _k_safe.end.x) - w
	var lx := clampf(base.x - w * 0.5, lo, maxf(lo, hi))
	var by := clampf(roundf(base.y), float(fs) + 2.0, _k_view.y - GameTheme.px(6.0))
	return Rect2(Vector2(roundf(lx), by - fs), Vector2(w, fs))

## Lane polish (10c): the first of `spots` (label baselines, centred) whose box is clear of the labels drawn so far,
## else (all taken, lane nits-2) the first that is not under the bar across the top; the box is taken either way.
## phone-tables: beside a side panel never one that it or the bar would cut; no such spot = an empty box, no words.
func _free_box(spots: Array, w: float, fs: int) -> Rect2:
	var top := bar_end(_k_safe)
	var box := Rect2()
	for sp: Vector2 in spots:
		var b := _label_box(sp, w, fs)
		if not _overlaps(b):
			_taken.append(b)
			return b
		if not box.has_area() and b.position.y >= top and not _on_panel(b):
			box = b
	if not box.has_area():
		box = _label_box(spots[0], w, fs)
		if not _k_panels.is_empty() and (_on_panel(box) or box.position.y < top):
			return Rect2()
	_taken.append(box)
	return box

func _overlaps(r: Rect2) -> bool:
	for o in _taken:
		if o.grow(2.0).intersects(r):
			return true
	return false

## Screen px per pin art px: one step bigger than the HUD scale (3 at 720p, 4 at 1080p).
static func pin_scale() -> float:
	return float(GameTheme.ui_scale + 1)

## A chunky arrowhead at `at`, pointing along `dir` (ink outline, waypoint colour fill).
func _arrow(at: Vector2, dir: Vector2, sc: float, col: Color) -> void:
	var n := Vector2(-dir.y, dir.x)
	var tip := at + dir * 4.0 * sc
	var a := at + n * 4.0 * sc - dir * sc
	var b := at - n * 4.0 * sc - dir * sc
	var ink := PackedVector2Array([tip + dir * sc * 1.5, a + (a - tip).normalized() * sc * 1.5 + n * sc * 0.5,
		b + (b - tip).normalized() * sc * 1.5 - n * sc * 0.5])
	canvas.draw_colored_polygon(ink, P.INK)
	canvas.draw_colored_polygon(PackedVector2Array([tip, a, b]), col)

func _name_width(id: int, nm: String, font: Font, fs: int) -> float:
	var c = _label_w.get(id)
	if c == null or c[0] != nm or c[2] != fs:
		c = [nm, font.get_string_size(nm, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x, fs]
		_label_w[id] = c
	return c[1]

func _dist_label(id: int, d: int, font: Font, fs: int) -> Array:
	var c = _dist_s.get(id)
	if c == null or c[0] != d or c[3] != fs:
		var t := dist_text(d)
		c = [d, t, font.get_string_size(t, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x, fs]
		_dist_s[id] = c
	return c

## Lane fs-fix-ui: "1 tile" / "19 tiles" (a bare "t" read as nothing).
static func dist_text(d: int) -> String:
	return "%d tile%s" % [d, "" if d == 1 else "s"]

func _pin_label(id: int, d: int, nm: String, font: Font, fs: int) -> Array:
	var c = _pin_s.get(id)
	if c == null or c[0] != d or c[1] != nm or c[4] != fs:
		var t := "%s  %s" % [nm, dist_text(d)]
		c = [d, nm, t, font.get_string_size(t, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x, fs]
		_pin_s[id] = c
	return c

## The pin for colour index i (built once, nearest-filtered when drawn scaled).
static func _pin_tex(i: int, home := false) -> Texture2D:
	i = posmod(i, Explore.WP_COLORS.size())
	var key := i + (100 if home else 0)    # lane qol-wp: house glyph textures cached apart
	if _pins.has(key):
		return _pins[key]
	var base := Color(Explore.WP_COLORS[i])
	var cols := {"#": P.INK, "h": base.lightened(0.35), "c": base, "d": base.darkened(0.3), "w": Color(1.0, 0.98, 0.9),
		"k": P.WOOD[1]}
	var bm: Array = HOUSE if home else PIN
	var img := Image.create(PIN_W, PIN_H, false, Image.FORMAT_RGBA8)
	for y in PIN_H:
		var row: String = bm[y]
		for x in PIN_W:
			var ch := row[x]
			if cols.has(ch):
				img.set_pixel(x, y, cols[ch])
	var tex := ImageTexture.create_from_image(img)
	_pins[key] = tex
	return tex

## MP-VIEW: whose waypoints: the sim's explore at N = 1 (as before), MY explore in a shared world.
func _ex(s):
	return MeView.explore(s, me) if MeView.is_mp(s) else s.explore
