extends Node2D
## v0.2.3 outposts (lane out-ui, 2026-12-14; design research/outposts-design.md rule 9). Owen: "if someone else
## comes to the border they sould be able to see were the border is to your land".
## Borders, view only (reads the sim, never writes it):
##   - every player's home square (Chebyshev Defs.COLONY_RADIUS round the crate: a SQUARE) and every outpost claim
##     (a circle, Outposts.claims) as a thin ring in the owner's player colour (MeView.color);
##   - AI civ territory (the settlement site circles sim.civs.owner_at tests, the same land placement refuses) in
##     the civ's map colour;
##   - MY land is always drawn; other players' land and AI territory only where the tiles are explored by me
##     (per ring segment: the segment's inside tile, MeView.explore(sim, me).is_explored).
## Hover (mouse over a tile): "<player>'s land" / "<civ> territory" (explored tiles only); "Your land" / "Your
## outpost's land" only while Build mode is on (at home it would be up all the time). A GameTooltip note above-right
## of the cursor in a screen-space CanvasLayer, stacked above the civ layer's settlement note when both show.
## Performance (max FPS is a standing rule): ONE CanvasItem (this node's _draw: two draw_multiline calls). The
## segment list is rebuilt only when the camera leaves the padded rect the last build covered, the zoom or the
## floating origin changes, or the signature (players, claims, my explored version when a non-own ring is near)
## changes, checked every CHECK_S; never per frame. Rings whose box misses the padded view are skipped (culled).

const Defs = preload("res://sim/defs.gd")
const Outposts = preload("res://sim/outposts.gd")
const MeView = preload("res://game/me_view.gd")
const Contract = preload("res://ui/contract.gd")
const CitizenView = preload("res://game/citizen_view.gd")   # tip_spot
const GameTheme = preload("res://ui/game_theme.gd")
const GameMenuBar = preload("res://ui/menu_bar.gd")

const TPX := Defs.TILE_PX
const CHECK_S := 0.5             # signature re-check (claims, players, explored)
const PAD_TILES := 40            # culling margin round the view: the camera may move this far before a rebuild
const SEG_TILES := 2.0           # ring segment length in tiles (each one is gated on its own explored test)
const HOVER_LAYER := 2           # same as the civ layer's note: above the night grade, under the map / HUD
const HOVER_S := 0.25            # hover text re-asked at most this often while the tile stays the same
const LINE_PX := 3.0             # ring width on screen (px), whatever the zoom
const INK_PX := 6.0              # the dark under-stroke that keeps the ring readable on any ground
const INK := Color(0.08, 0.06, 0.05, 0.6)

var main
var enabled := true              # tests / bench: borders off (nothing drawn, nothing rebuilt)
var mouse_local := Vector2.INF   # tests / tools: a screen point used instead of the real mouse (INF = the mouse)
var rebuilds := 0                # tests / bench: how many times the segment list was rebuilt
var segments := 0                # tests / bench: segments in the last build
var rings: Array = []            # tests: rings in the last build [{who: "p"/"c", id, c, r, square, own}]

var _sim
var _me := -1
var _zoom := 0.0
var _origin := Vector2.INF
var _covered := Rect2()          # tile rect (x unwrapped near the camera) the last build covered
var _sig := 0
var _others_near := false        # a ring that is not mine touched the last build's area (drawn or still unexplored)
var _check_t := 99.0
var _pts := PackedVector2Array()
var _cols := PackedColorArray()
var _width := 2.0

var _hover_layer: CanvasLayer
var _hover_box: PanelContainer
var _hover_label: Label
var _hover_tile := Vector2i(1 << 30, 0)
var _hover_t := 99.0

func _ready() -> void:
	z_index = 2   # above the world fog (z 1): your border shows even over land you haven't walked; others' rings are explored-gated
	_hover_layer = CanvasLayer.new()
	_hover_layer.layer = HOVER_LAYER
	_hover_layer.visible = false
	add_child(_hover_layer)
	var root := Control.new()
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	GameTheme.apply(root)
	_hover_layer.add_child(root)
	_hover_box = PanelContainer.new()
	_hover_box.name = "BorderHover"
	_hover_box.theme_type_variation = &"GameTooltip"
	_hover_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(_hover_box)
	_hover_label = Label.new()
	GameTheme.set_font(_hover_label, 1)
	_hover_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_hover_box.add_child(_hover_label)

## A new world (load / title): everything is rebuilt on the next update.
func reset() -> void:
	_sim = null
	_sig = 0
	_covered = Rect2()
	_pts.clear()
	_cols.clear()
	rings.clear()
	segments = 0
	_others_near = false
	_hover_tile = Vector2i(1 << 30, 0)
	if _hover_layer != null:
		_hover_layer.visible = false
	queue_redraw()

## main._process (world shown): cam_ux / cam_y = the camera's unwrapped world px; vp = the view size in world px.
func update_view(cam_ux: float, cam_y: float, vp: Vector2, delta: float) -> void:
	var sim = main.sim if main != null else null
	if sim == null or not enabled:
		if not _pts.is_empty():
			reset()
		_hover_off()
		return
	var me: int = int(main.me)
	var z: float = float(main.zoom)
	var org := Vector2(main.chunks.origin_x, main.chunks.origin_y)
	var view := Rect2(cam_ux / TPX - vp.x / TPX * 0.5, cam_y / TPX - vp.y / TPX * 0.5, vp.x / TPX, vp.y / TPX)
	var need: bool = sim != _sim or me != _me or org != _origin or not _covered.encloses(view)
	if z != _zoom:
		_zoom = z
		_width = LINE_PX / maxf(z, 0.01)
		queue_redraw()           # the width only: the segment list holds
	_check_t += delta
	if _check_t >= CHECK_S or need:
		_check_t = 0.0
		var sg := _signature(sim, me, view)
		if sg != _sig:
			_sig = sg
			need = true
	if need:
		_sim = sim
		_me = me
		_origin = org
		_rebuild(sim, me, cam_ux / TPX, view.grow(PAD_TILES))
	_update_hover(sim, me, delta)

func _draw() -> void:
	if _pts.is_empty():
		return
	draw_multiline(_pts, INK, INK_PX / maxf(_zoom, 0.01))
	draw_multiline_colors(_pts, _cols, _width)

# --- Rings ----------------------------------------------------------------------------------------------------

## Players' homes + claims + civ sites near the view, plus my explored version when a ring that is not mine is
## among them (the explore version moves every few ticks; it only matters for others' rings).
func _signature(sim, me: int, view: Rect2) -> int:
	var a: Array = [me]
	for p in sim.players:
		if p.colony != null:
			a.append(p.pid)
			a.append(p.colony.home)
	for e in Outposts.claims(sim):
		a.append(e.pid)
		a.append(e.bid)
		a.append(e.c)
		a.append(e.r)
	if sim.held_towns != null and not sim.held_towns.rows.is_empty():
		for sid in sim.held_towns.rows:
			a.append(sid)
			a.append(sim.held_towns.holder(sid))
	var others := _others_near           # set before the explored gate: a hidden ring must still see the reveal
	if not others and sim.civs != null:
		var g := view.grow(PAD_TILES)
		others = not sim.civs.settlements_in_rect(floori(g.position.x), floori(g.position.y), ceili(g.size.x),
			ceili(g.size.y)).is_empty()
	if others:
		var ex = _explore(sim, me)
		a.append(ex.version if ex != null else -1)
	return hash(a)

func _explore(sim, me: int):
	if me == 0 and "explore" in sim and sim.explore != null:
		return sim.explore
	return MeView.explore(sim, me) if me >= 0 and me < sim.players.size() else null

## The segment list for the rings whose box touches `area` (tile rect, x unwrapped near the camera at cam_tx).
func _rebuild(sim, me: int, cam_tx: float, area: Rect2) -> void:
	rebuilds += 1
	_covered = area
	_pts.clear()
	_cols.clear()
	rings.clear()
	_others_near = false
	var ex = _explore(sim, me)
	var ctx := floori(cam_tx)
	var R := Defs.COLONY_RADIUS
	for p in sim.players:
		if p.colony == null:
			continue
		var own: bool = int(p.pid) == me
		_ring(ex, "p", int(p.pid), p.colony.home, R, true, own, MeView.color(sim, int(p.pid)), ctx, area)
	for e in Outposts.claims(sim):
		var own: bool = int(e.pid) == me
		_ring(ex, "p", int(e.pid), e.c, int(e.r), false, own, MeView.color(sim, int(e.pid)), ctx, area)
	if sim.civs != null:
		for sid in sim.civs.settlements_in_rect(floori(area.position.x), floori(area.position.y), ceili(area.size.x),
				ceili(area.size.y)):
			var s: Dictionary = sim.civs.sets[sid]
			var cid := int(s.civ)
			_ring(ex, "c", cid, Vector2i(int(s.x), int(s.y)), int(s.r), false, false, site_color(sim, sid), ctx, area)
	segments = _pts.size() / 2
	queue_redraw()

## A civ's map colour, the one its settlement signs have (game/civ_marks.gd). The sim keeps it as a number, 0xRRGGBB.
static func civ_color(sim, cid: int) -> Color:
	if not sim.civs.civs.has(cid):
		return Color.WHITE
	return Color.hex(int(sim.civs.civs[cid].color) << 8 | 0xff)

## war-l6: a town somebody holds has its holder's colour.
static func site_color(sim, sid: int) -> Color:
	var pid: int = sim.held_towns.holder(sid) if sim.held_towns != null else -1
	return MeView.color(sim, pid) if pid >= 0 else civ_color(sim, int(sim.civs.sets[sid].civ))

## One ring: a square (Chebyshev r round c: tiles c-r .. c+r) or a circle (the tiles dx*dx+dy*dy <= r*r: drawn at
## radius r + 0.5 round the tile's centre). Segments of SEG_TILES; a segment of a ring that is not mine is kept only
## when its inside tile is explored by me. Skipped whole when its box misses `area`.
func _ring(ex, who: String, id: int, c: Vector2i, r: int, square: bool, own: bool, col: Color, ctx: int,
		area: Rect2) -> void:
	var ux := ctx - Defs.wrap_dx(ctx, c.x)           # the centre's unwrapped x nearest the camera
	var box := Rect2(ux - r, c.y - r, 2 * r + 1, 2 * r + 1)
	if not box.intersects(area):
		return
	if not own:
		_others_near = true
	if not own and ex == null:
		return
	rings.append({"who": who, "id": id, "c": c, "r": r, "square": square, "own": own})
	var cl := Color(col.r, col.g, col.b, 0.9)
	var n0 := _pts.size()
	if square:
		var x0 := float(ux - r)
		var y0 := float(c.y - r)
		var x1 := float(ux + r + 1)
		var y1 := float(c.y + r + 1)
		var side := float(2 * r + 1)
		var n := ceili(side / SEG_TILES)
		for i in n:
			var a := side * i / n
			var b := side * (i + 1) / n
			var m := floori((a + b) * 0.5)
			_seg(ex, own, cl, area, Vector2(x0 + a, y0), Vector2(x0 + b, y0), Vector2i(int(x0) + m, int(y0)))
			_seg(ex, own, cl, area, Vector2(x0 + a, y1), Vector2(x0 + b, y1), Vector2i(int(x0) + m, int(y1) - 1))
			_seg(ex, own, cl, area, Vector2(x0, y0 + a), Vector2(x0, y0 + b), Vector2i(int(x0), int(y0) + m))
			_seg(ex, own, cl, area, Vector2(x1, y0 + a), Vector2(x1, y0 + b), Vector2i(int(x1) - 1, int(y0) + m))
	else:
		var cx := ux + 0.5
		var cy := c.y + 0.5
		var rr := r + 0.5
		var n := maxi(16, ceili(TAU * rr / SEG_TILES))
		var prev := Vector2(cx + rr, cy)
		for i in range(1, n + 1):
			var t := TAU * i / n
			var p := Vector2(cx + cos(t) * rr, cy + sin(t) * rr)
			var m := (prev + p) * 0.5
			var inside := Vector2(cx, cy) + (m - Vector2(cx, cy)) * ((rr - 0.75) / rr)   # a tile just inside the edge
			_seg(ex, own, cl, area, prev, p, Vector2i(floori(inside.x), floori(inside.y)))
			prev = p
	if _pts.size() == n0:
		rings.pop_back()                              # nothing of it drawn (unexplored / off the padded view)

## One segment a -> b in tiles (x unwrapped); `probe` = the inside tile the explored gate reads.
func _seg(ex, own: bool, col: Color, area: Rect2, a: Vector2, b: Vector2, probe: Vector2i) -> void:
	if not area.has_point((a + b) * 0.5) and not area.has_point(a) and not area.has_point(b):
		return
	if not own and not ex.is_explored(posmod(probe.x, Defs.WORLD_W), probe.y):
		return
	_pts.append(Vector2(a.x * TPX - _origin.x, a.y * TPX - _origin.y))
	_pts.append(Vector2(b.x * TPX - _origin.x, b.y * TPX - _origin.y))
	_cols.append(col)

# --- Hover ----------------------------------------------------------------------------------------------------

## The line for a tile ("" = none): others' land / civ territory where I explored it; mine only in Build mode.
func land_text(sim, me: int, t: Vector2i) -> String:
	var w := Vector2i(posmod(t.x, Defs.WORLD_W), t.y)
	if w.y < 0 or w.y >= Defs.WORLD_H:
		return ""
	var pid := Outposts.land_owner(sim, w)
	if pid == me:
		var bm = main.get("build_mode") if main != null else null
		if bm == null or not bm.is_active():
			return ""
		var col = sim.colony if me == 0 else MeView.colony(sim, me)
		return "Your outpost's land" if Outposts.outpost_at(col, w) >= 0 else "Your land"
	var ex = _explore(sim, me)
	if ex == null or not ex.is_explored(w.x, w.y):
		return ""
	if pid >= 0:
		return "%s's land" % MeView.label(sim, pid)
	if sim.civs != null:
		if sim.held_towns != null:                      # war-l6: a town somebody took is no longer theirs
			for sid in sim.held_towns.rows:
				var s: Dictionary = sim.civs.sets[sid]
				var d := Vector2i(Defs.wrap_dx(w.x, int(s.x)), w.y - int(s.y))
				if d.length_squared() <= int(s.r) * int(s.r):
					var hp: int = sim.held_towns.holder(sid)
					return "Land of the town you took" if hp == me else "Land of a town %s took" % MeView.label(sim, hp)
		var cid: int = sim.civs.owner_at(w.x, w.y)
		if cid >= 0:
			if Contract.civ_title(sim, cid, MeView.trade(sim, me) if me > 0 else sim.trade) == Contract.FAR_NATION:
				return "Land of a distant nation"      # lane ui-words: no name before we have met
			var nm: String = sim.civs.civ_name(cid)
			return ("%s territory" % nm) if nm != "" else "Their territory"
	return ""

func _update_hover(sim, me: int, delta: float) -> void:
	_hover_t += delta
	var vp := get_viewport()
	var scr: Vector2 = mouse_local
	if scr == Vector2.INF:
		scr = main.mouse_override if main.mouse_override != null else vp.get_mouse_position()
	var on: bool = is_visible_in_tree() and (mouse_local != Vector2.INF or vp.get_visible_rect().has_point(scr))
	if not on:
		_hover_off()
		return
	var tile: Vector2i = main.screen_to_tile(scr)
	if tile != _hover_tile or _hover_t >= HOVER_S:
		_hover_tile = tile
		_hover_t = 0.0
		var line := land_text(sim, me, tile)
		GameTheme.set_note(_hover_label, line)
	var show: bool = _hover_label.text != "" and not main.on_just_placed()
	if _hover_layer.visible != show:
		_hover_layer.visible = show
	if not show:
		return
	var civ_box = _civ_box()
	GameTheme.fit_note(_hover_box)
	var view := vp.get_visible_rect().size
	var p := _hover_pos(scr, _hover_box.size, view, civ_box)
	var tip: Rect2 = main.hud_colony.tip_rect()
	if tip.has_area():                        # nits-1224: a building in hand: off its tip and the map's labels
		p = CitizenView.tip_spot(p, scr, _hover_box.size, view, main.map_labels() + [tip]).round()
	else:                                     # own-levers: nothing in hand: above the Home pin and its name
		var wm = main.get("wp_markers")
		if wm != null:
			p = _off_marks(p, _hover_box.size, view, wm.mark_rects())
	if _hover_box.position != p:
		_hover_box.position = p

## The civ layer's settlement note, when it shows (mine stacks above it).
func _civ_box():
	var cl = main.get("civ_layer") if main != null else null
	if cl == null or not cl.has_method(&"hover_shown") or not cl.hover_shown():
		return null
	var b = cl.get("_hover_box")
	return b if b is Control else null

## Where every hover note goes (GameTheme.note_spot); above the civ note when that is up, on its side of the mouse.
static func _hover_pos(at: Vector2, sz: Vector2, view: Vector2, civ_box) -> Vector2:
	if civ_box == null:
		return GameTheme.note_spot(at, sz, view)
	var m := GameTheme.px(2)
	var cr := Rect2(civ_box.position, civ_box.size)
	var p := Vector2(cr.position.x, cr.position.y - sz.y - m)
	if cr.position.x < at.x:                  # the civ note is left of the mouse: share its right edge
		p.x = cr.end.x - sz.x
	if p.y < m:
		p.y = cr.end.y + m
	p.x = clampf(p.x, m, maxf(m, view.x - sz.x - m))
	p.y = clampf(p.y, m, maxf(m, view.y - sz.y - m))
	return p.round()

## Lane own-levers: the Home pin and its name lay over "Your land". A note that would sit on a marker goes above it,
## or below when there is no room above.
static func _off_marks(p: Vector2, sz: Vector2, view: Vector2, marks: Array) -> Vector2:
	var m := GameTheme.px(2)
	var up := GameMenuBar.lift_over(p, sz, marks, m)
	if up >= m or up == p.y:
		return Vector2(p.x, up).round()
	var down := p.y
	for _pass in marks.size():
		for r: Rect2 in marks:
			if Rect2(Vector2(p.x, down), sz).intersects(r):
				down = r.end.y + m
	return Vector2(p.x, down).round() if down + sz.y <= view.y - m else p

func _hover_off() -> void:
	if _hover_layer != null and _hover_layer.visible:
		_hover_layer.visible = false
	_hover_tile = Vector2i(1 << 30, 0)

## The line shown now ("" when hidden). Tests / tools.
func hover_text() -> String:
	return GameTheme.note_text(_hover_label) if hover_shown() else ""

func hover_shown() -> bool:
	return _hover_layer != null and _hover_layer.visible and _hover_label.text != ""

## Tests / tools: the box of the note on screen.
func hover_rect() -> Rect2:
	return _hover_box.get_global_rect() if hover_shown() else Rect2()
