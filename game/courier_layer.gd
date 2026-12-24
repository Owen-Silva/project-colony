extends Node2D
## Letter couriers walking between colonies (lane letters, 2026-12-10). View only: reads sim.letters
## (couriers, courier_pos) and never writes sim state. Owen: "insted of a regular chat i want it to be letters
## that are sent and someone has to deliver it to other colonys" + "it needs to be obvious it is a courier
## though and what colony its from".
##
## So every courier reads as a courier from a named colony, at 1x and in forest:
##   - the courier outfit (game/art/courier_art.gd, built here on the first courier): tabard + messenger cap in
##     the SENDER's colour, a white letter with a red seal held out in front (on the way there), a satchel, a
##     gift parcel on the back while it carries goods, the sender's banner (colour field, white envelope) on a
##     pole over its back; walk frames advance with the distance walked; facing from courier_pos.
##   - a world label "Courier · Sam's colony" ("Ship · ..." / "Barge · ..." / "Plane · ..." for a vessel letter) in the sender's colour (the hero name plates' rules: outlined
##     pixel font at a fixed screen size, CanvasLayer 2 following the viewport). Lane letters-art (labels): it never
##     prints over a world label already on screen (the Home / waypoint names and distances: waypoint_markers'
##     de-clutter boxes) or an earlier courier's label: it is lifted just clear of them (at most MAX_NUDGE_LINES
##     lines), else left out for that frame (label_shift, the waypoint labels' "never over an earlier one" rule).
##   - an x-ray ghost: a faint copy of the courier drawn above the y-sorted world (z GHOST_Z), so a courier
##     walking under canopies or behind houses still shows through them; unoccluded it blends to itself.
##   - a hover card: "Courier from Sam's colony", "carrying a letter (+ a gift)" / "Courier walking home" /
##     "letter lost"; ONLY the sender or the recipient also reads where it goes ("to Jake's colony"). The
##     letter text is never shown.
## Fog: my own couriers always show; anyone else's only on my LIVE vision (MeView.sees_live: the rule for other
## players' walking units). x wraps east-west (nearest copy to the camera, like caravan_layer).
## Cost: no letters object or no courier and nothing on screen = one property read and two compares per frame, plus
## a main.net read while the sprite set is not built (single player only; no nodes made until the first courier).
## With couriers: per courier one courier_pos (as caravan_layer's pos_of) and a rect test; node work only for couriers
## in view; walkers, label plates and textures pooled.
## One-off costs (lane letters-art perf): the courier sprite set (CourierArt.build: 20 images painted + uploaded,
## ~8 ms on the cloud's software renderer, art_usec) on a multiplayer world's first frame (a load frame; letters are
## MP only) or the first frame a letters object exists (tools/tests), never on the first courier's frame; a sender's
## two banner frames on that colour's first courier; the hover card's
## Controls on the first hover (not on the first courier). Per frame per courier nothing is allocated but the
## sim's courier_pos result; texture names are precomputed and each walker keeps its sender's banner pair.
##
## Letters by vessel (v0.2.3 views, lane v023-views2): a courier with c.mode != 0 (DT.M_BARGE / M_SHIP / M_PLANE,
## sim/letters.gd) is drawn as that vessel instead of the walker: a river barge, a cargo ship or a cargo plane
## (DT.MODE_VESSEL) along its waypoint path at courier_pos, with game/vessel_layer.gd's art and pose (the shared
## CaravanLayer.Rides pool: boats mirrored to face their heading, planes rotated to their straight line, climbing /
## landing over CLIMB_TILES with their shadow under them). The sender's colour flies on the vessel's flag; the label
## sits over the vessel; the boat's x-ray copy shows under canopies like a walker's (an airborne plane is drawn over
## everything already); the hover card names the vessel ("Ship from Sam's colony", "Plane flying home").

const Defs = preload("res://sim/defs.gd")
const Art = preload("res://game/art/art.gd")
const CourierArt = preload("res://game/art/courier_art.gd")
const MeView = preload("res://game/me_view.gd")
const PixelFont = preload("res://ui/theme/pixel_font.gd")
const GameTheme = preload("res://ui/game_theme.gd")
const DT = preload("res://sim/transport/defs_transport.gd")
const CaravanLayer = preload("res://game/caravan_layer.gd")
const Rides = CaravanLayer.Rides
const Ride = CaravanLayer.Ride
const VESSEL_WORD := {DT.M_BARGE: "Barge", DT.M_SHIP: "Ship", DT.M_PLANE: "Plane"}

const TPX := Defs.TILE_PX
const WPX := float(Defs.WORLD_W * Defs.TILE_PX)
const VIEW_PAD := 64.0             # px round the view: couriers just off screen are placed too (no pop-in)
const STRIDE := 6.0                # px walked per walk frame (4 frames = one step cycle; a trader's stride)
const FLAP := 9.0                  # px walked per banner flap frame
const TELEPORT_PX := 96.0          # a jump this big (load, seam copy change) restarts the walk cycle
const GHOST_Z := 1                 # x-ray copy: above the y-sorted world (trees, houses), like civ smoke
const GHOST_ALPHA := 0.62          # strong enough to read under a canopy at 1x (0.42 was murky in run 2's forest shot)
const LABEL_LIFT := 42.0           # px above the feet: over the banner's finial
## Hover box round the feet (px, facing right): body, letter and banner.
const HIT := Rect2(-15.0, -37.0, 25.0, 38.0)
const HOVER_LAYER := 2
const PREFIX := "Courier · "
const LABEL_GAP := 2.0             # screen px kept between a courier label and another label (waypoint_markers' grow(2))
const MAX_NUDGE_LINES := 3.0       # a label is lifted at most this many font lines, else left out that frame

## Tests / shot tools only: read this letters object instead of sim.letters (null in the game).
static var letters_override = null

## The letters object to draw from (null until the first letter; a sim without the field reads as none).
static func letters_of(s):
	if letters_override != null:
		return letters_override
	return s.get(&"letters") if s != null else null

## "Sam's colony" (username, else "Player N").
static func colony_name(s, pid: int) -> String:
	return MeView.label(s, pid) + "'s colony"

## The world label over a courier: "Courier · Sam's colony"; a vessel letter (`mode` != 0) names its vessel:
## "Ship · Sam's colony", "Barge · ...", "Plane · ..." (the hover card's word).
static func label_text(s, pid: int, mode: int = 0) -> String:
	if mode != 0 and VESSEL_WORD.has(mode):
		return String(VESSEL_WORD[mode]) + " · " + colony_name(s, pid)
	return PREFIX + colony_name(s, pid)

## The hover card's lines for courier `c` as seen by player `me`. Where it goes ("to Jake's colony") only for
## its sender or its recipient; never the letter's text.
static func hover_lines(s, c: Dictionary, viewer: int) -> PackedStringArray:
	var out := PackedStringArray()
	var from := int(c.get("pid", 0))
	var to := int(c.get("to", 0))
	var private := viewer == from or viewer == to
	var gift := int(c.get("n", 0)) > 0
	var mode := int(c.get("mode", 0))
	var who := String(VESSEL_WORD.get(mode, "Courier"))
	var home := (who + (" flying home" if mode == DT.M_PLANE else " sailing home")) if mode != 0 else "Courier walking home"
	out.append(who + " from " + colony_name(s, from))
	if bool(c.get("lost", false)):
		out.append(home)
		out.append("letter lost")
		if private:
			out.append("to " + colony_name(s, to))
	elif int(c.get("leg", 0)) == 0:
		out.append("carrying a letter + a gift" if gift else "carrying a letter")
		if private:
			out.append("to " + colony_name(s, to))
	else:
		out.append(home + " + a gift" if gift else home)
		if private:
			out.append("delivered to " + colony_name(s, to))
	return out

## One pooled courier: a y-sorted node (banner, gift, body, tabard), its x-ray copy and its shadow.
class Walker extends RefCounted:
	var node: Node2D
	var sp: Array = []             # [banner, bundle, body, tabard] under node
	var ghost: Node2D
	var gp: Array = []             # the same four under ghost
	var sh: Sprite2D
	var c: Dictionary              # the courier placed this frame (sim's dict; read only)
	var dist := 0.0
	var last := Vector2.INF
	var stamp := 0
	var look := -1                 # pose * 4 + frame (+ 8 with the gift): re-texture only on change
	var pid := -1                  # sender the tint / banner belong to
	var tint := Color.WHITE
	var flap := -1
	var hkey := -1                 # hover text key (leg, lost, gift, viewer) the card was built for
	var ban: Array = []            # [flap 0, flap 1] banner textures of `pid`'s colour

## Name plates layer (CanvasLayer 2, follows the viewport): draws the queued labels.
class Plates extends Node2D:
	var cl
	func _draw() -> void:
		cl._draw_labels(self)

var main                           # game/main.gd (optional: tests set the fields below directly)
var sim
var ysort: Node2D
var origin_x := 0.0
var origin_y := 0.0
var alpha := 1.0                   # frame fraction between the last two ticks (main's clock)
var me := 0                        # MP-VIEW: my pid (pushed by main): whose fog hides couriers, who reads "to"
var zoom := 1.0                    # world zoom (main.zoom): the labels keep a fixed screen size
var mouse_local := Vector2.INF     # tests: hover point in layer-local px (INF = the real mouse)

# counters (bench / tests)
var couriers_shown := 0
var work_frames := 0               # frames that did any courier work (0 while no courier exists)
var last_usec := 0
var worst_usec := 0
var art_usec := -1                 # what building the courier sprite set took (-1 = not built yet)
var labels_nudged := 0             # labels lifted clear of another label this frame
var labels_skipped := 0            # labels left out this frame (no clear spot within MAX_NUDGE_LINES)

## Tests / tools: screen boxes (Array of Rect2, viewport px) to keep labels off instead of the waypoint labels.
var avoid_override = null

var _art = null                    # courier sprites: {tex, org} (built by _build_art on an MP world's first frame)
var _shared = null                 # the shared Art set (shadows)
var _tex := {}                     # banner textures: "rrggbb" -> [flap 0, flap 1]
var _live := {}                    # courier id -> Walker
var _free: Array = []
var _all: Array = []
var _frame := 0
var _view := Rect2()               # view in tiles, x unwrapped (camera space)
var _cam_ux := 0.0
var _ghosts: Node2D
var _plates_layer: CanvasLayer
var _plates: Plates
var _lab_pos := PackedVector2Array()
var _lab_col := PackedColorArray()
var _lab_w := PackedFloat32Array()
var _lab_txt: Array = []
var _lab_rect: Array = []          # each drawn label's screen box (viewport px) after the de-clutter
var _avoid: Array = []             # screen boxes taken this frame (reused)
var _lab_n := 0
var _lab_was := 0
var _names := {}                   # pid * 4 + mode -> [source name, label text, width]
var _hover_layer: CanvasLayer
var _hover_box: PanelContainer
var _hover_label: Label
var _hover_id := -1
var _k_body := PackedStringArray()   # texture names by e * FRAMES + f (no string formatting per walk frame)
var _k_tabard := PackedStringArray()
var _k_bundle := PackedStringArray()
var _rides: Rides = null           # vessel couriers' barges / ships / planes (made on the first one)

## The courier sprite set: the art recipe's s.add() sink (textures + origins).
class Sink extends RefCounted:
	var tex := {}
	var org := {}
	func add(name: String, im: Image, origin: Vector2i) -> void:
		tex[name] = ImageTexture.create_from_image(im)
		org[name] = Vector2(origin)

## The world hidden (map open, title): the CanvasLayers do not inherit that, so hide the labels and the card
## here; the next update_view after the world shows again turns them back on.
func _notification(what: int) -> void:
	if what == NOTIFICATION_VISIBILITY_CHANGED and not is_visible_in_tree():
		if _plates_layer != null:
			_plates_layer.visible = false
		if _hover_layer != null:
			_hover_layer.visible = false
		_hover_id = -1

func _exit_tree() -> void:
	for w: Walker in _all:
		if is_instance_valid(w.node):
			w.node.queue_free()
	if _rides != null:
		_rides.free_nodes()

## Pull what main knows (sim, y-sort parent, floating origin, zoom).
func _pull() -> void:
	if main == null:
		return
	sim = main.sim
	if ysort == null:
		ysort = main.ysort
	origin_x = main.chunks.origin_x
	origin_y = main.chunks.origin_y
	zoom = float(main.zoom)

## Per frame (main calls it next to caravan_layer.update_view): camera centre in unwrapped world px, the view
## size in world px and the clock's interpolation alpha.
func update_view(cam_ux: float, cam_y: float, vp: Vector2, p_alpha: float = 1.0) -> void:
	_pull()
	var lt = letters_of(sim)
	if _art == null and (lt != null or (main != null and main.get(&"net") != null)):
		_build_art()    # an MP world's first frame, not the first courier's (the 8 ms first-courier frame)
	if (lt == null or lt.couriers.is_empty()) and _live.is_empty() and _lab_was == 0 \
			and (_rides == null or _rides.live.is_empty()):
		return
	var t0 := Time.get_ticks_usec()
	alpha = p_alpha
	work_frames += 1
	_frame += 1
	couriers_shown = 0
	_lab_n = 0
	if _rides != null:
		_rides.frame = _frame
		_rides.shown = 0
	if lt != null and not lt.couriers.is_empty() and ysort != null:
		_cam_ux = cam_ux
		_view = Rect2((cam_ux - vp.x * 0.5 - VIEW_PAD) / TPX, (cam_y - vp.y * 0.5 - VIEW_PAD) / TPX,
			(vp.x + VIEW_PAD * 2.0) / TPX, (vp.y + VIEW_PAD * 2.0) / TPX)
		var ex = MeView.explore(sim, me)
		var tf := float(sim.tick) - 1.0 + alpha
		for c: Dictionary in lt.couriers:
			var pr: Array = lt.courier_pos(c, tf)
			var p: Vector2 = pr[0]
			var wx := p.x * TPX
			var nx := _cam_ux + fposmod(wx - _cam_ux + WPX * 0.5, WPX) - WPX * 0.5
			if not _view.has_point(Vector2(nx / TPX, p.y)):
				continue
			if int(c.pid) != me and not MeView.sees_live(ex, floori(p.x), floori(p.y)):
				continue
			if int(c.get("mode", 0)) != 0:
				_show_ride(lt, c, pr, Vector2(nx - origin_x, p.y * TPX - origin_y), tf)
				continue
			_show(c, Vector2(nx - origin_x, p.y * TPX - origin_y).round(), int(pr[1]))
	_sweep()
	if _rides != null:
		_rides.sweep()
	_labels_update()
	_update_hover()
	last_usec = Time.get_ticks_usec() - t0
	worst_usec = maxi(worst_usec, last_usec)

## New game / load: drop every courier.
func reset() -> void:
	for id in _live.keys():
		_release(_live[id])
	_live.clear()
	if _rides != null:
		_rides.clear()
	_names.clear()
	_lab_n = 0
	_labels_update()
	if _hover_layer != null:
		_hover_id = -1
		_hover_layer.visible = false

## Pool size (tests: stays bounded).
func pool_size() -> int:
	return _all.size()

## Labels drawn this frame (tests / tools).
func label_count() -> int:
	return _lab_n

func label_at(i: int) -> String:
	return String(_lab_txt[i]) if i >= 0 and i < _lab_n else ""

func label_color(i: int) -> Color:
	return _lab_col[i] if i >= 0 and i < _lab_n else Color.TRANSPARENT

## Label i's screen box (viewport px, after the de-clutter). Tests / tools.
func label_rect(i: int) -> Rect2:
	if i < 0 or i >= _lab_n or i >= _lab_rect.size():
		return Rect2()
	var r: Rect2 = _lab_rect[i]
	return r

## Is courier `id` drawn this frame (tests)?
func shown(id: int) -> bool:
	return _live.has(id) or (_rides != null and _rides.live.has(id))

## The walker node of courier `id` (tests / shot tools), or null.
func node_of(id: int) -> Node2D:
	return (_live[id] as Walker).node if _live.has(id) else null

## The vessel node carrying courier `id` (tests / shot tools), or null.
func ride_of(id: int) -> Node2D:
	if _rides == null or not _rides.live.has(id):
		return null
	return (_rides.live[id] as Ride).node

## Ride pool size (tests: stays bounded).
func ride_pool_size() -> int:
	return _rides.all.size() if _rides != null else 0

# --- Couriers -----------------------------------------------------------------------------------------

## A vessel courier (c.mode != 0): its barge / ship / plane at `ground` (layer px), heading from the motion along
## its path, a plane's height from its flight time (climb / land over CLIMB_TILES at the letter's ticks per tile).
func _show_ride(lt, c: Dictionary, pr: Array, ground: Vector2, tf: float) -> void:
	var mode := int(c.mode)
	var kind := int(DT.MODE_VESSEL.get(mode, DT.V_SHIP))
	var p: Vector2 = pr[0]
	var head := Rides.head_of(p, lt.courier_pos(c, tf + 0.5)[0])
	if head.length_squared() < 1e-8:
		head = Rides.head_of(lt.courier_pos(c, tf - 0.5)[0], p)
	if head.length_squared() < 1e-8:
		head = Vector2(float(pr[1]), 0.0)
	var alt := 0.0
	if mode == DT.M_PLANE:
		var cum: PackedInt32Array = lt.cum_of(c)
		if not cum.is_empty():
			alt = Rides.alt_at(tf - float(c.t0), float(cum[cum.size() - 1]), float(DT.LETTER_TPT.get(mode, 2)))
	if _rides == null:
		_ghost_root()
		_rides = Rides.new(self, ysort, _ghosts)
		_rides.frame = _frame
	var pid := int(c.pid)
	var r: Ride = _rides.place(int(c.id), kind, MeView.color(sim, pid), ground, head, alt, true, c)
	couriers_shown += 1
	var top := r.node.position + Vector2(0.0, Rides.top_of(r) - 4.0 + LABEL_LIFT)
	_plate(pid, top, r.tint, mode)

func _show(c: Dictionary, pos: Vector2, face: int) -> void:
	var id := int(c.id)
	var w: Walker = _live.get(id)
	if w == null:
		w = _take()
		_live[id] = w
	w.stamp = _frame
	w.c = c
	couriers_shown += 1
	if w.last != Vector2.INF:
		var d := pos.distance_to(w.last)
		w.dist = 0.0 if d > TELEPORT_PX else w.dist + d
	w.last = pos
	var sx := -1.0 if face < 0 else 1.0
	if w.node.position != pos or w.node.scale.x != sx:
		w.node.position = pos
		w.node.scale.x = sx
		w.ghost.position = pos
		w.ghost.scale.x = sx
	if not w.node.visible:
		w.node.visible = true
		w.ghost.visible = true
	var pid := int(c.pid)
	if pid != w.pid:
		w.pid = pid
		w.tint = MeView.color(sim, pid)
		(w.sp[3] as Sprite2D).modulate = w.tint
		(w.gp[3] as Sprite2D).modulate = w.tint
		w.ban = _banner_pair(w.tint)
		w.flap = -1
	var e := 1 if int(c.leg) == 0 and not bool(c.get("lost", false)) else 0
	var f := int(w.dist / STRIDE) % CourierArt.FRAMES
	var gift := int(c.get("n", 0)) > 0
	var look := e * 4 + f + (8 if gift else 0)
	if look != w.look:
		w.look = look
		_skin(w, 2, _k_body[e * CourierArt.FRAMES + f])
		_skin(w, 3, _k_tabard[e * CourierArt.FRAMES + f])
		if gift:
			_skin(w, 1, _k_bundle[f])
		(w.sp[1] as Sprite2D).visible = gift
		(w.gp[1] as Sprite2D).visible = gift
	var fl := int(w.dist / FLAP) % 2
	if fl != w.flap:
		w.flap = fl
		var bt: Texture2D = w.ban[fl]
		(w.sp[0] as Sprite2D).texture = bt
		(w.gp[0] as Sprite2D).texture = bt
	w.sh.position = pos
	w.sh.visible = w.sh.texture != null
	_plate(pid, pos, w.tint)

func _skin(w: Walker, i: int, name: String) -> void:
	var t: Texture2D = _art.tex.get(name)
	var a: Sprite2D = w.sp[i]
	var g: Sprite2D = w.gp[i]
	a.texture = t
	g.texture = t
	if t != null:
		a.offset = -_art.org[name]
		g.offset = a.offset

## The sender's banner for colour `tint`: [flap 0, flap 1], both built on that colour's first courier (then kept
## on the walker: no lookup per flap).
func _banner_pair(tint: Color) -> Array:
	var key := tint.to_html(false)
	var pair: Array = _tex.get(key, [])
	if pair.is_empty():
		pair = [ImageTexture.create_from_image(CourierArt.banner(tint, 0)), ImageTexture.create_from_image(CourierArt.banner(tint, 1))]
		_tex[key] = pair
	return pair

# --- Labels -------------------------------------------------------------------------------------------

## Queue "Courier · Sam's colony" (a vessel letter: "Ship · Sam's colony") over a courier's feet. Text and width
## are rebuilt only when the name changes (cached per sender and mode).
func _plate(pid: int, foot: Vector2, col: Color, mode: int = 0) -> void:
	var nm := ""
	if pid >= 0 and pid < sim.players.size():
		nm = String(sim.players[pid].name)
	var nk := pid * 4 + mode
	var rec: Array = _names.get(nk, [])
	if rec.is_empty() or String(rec[0]) != nm:
		var txt := label_text(sim, pid, mode)
		rec = [nm, txt, float(PixelFont.text_width(txt))]
		_names[nk] = rec
	if _lab_n >= _lab_txt.size():
		var n := _lab_n + 4
		_lab_txt.resize(n)
		_lab_pos.resize(n)
		_lab_col.resize(n)
		_lab_w.resize(n)
	_lab_txt[_lab_n] = rec[1]
	_lab_w[_lab_n] = rec[2]
	_lab_pos[_lab_n] = (foot + Vector2(0.0, -LABEL_LIFT)).round()
	_lab_col[_lab_n] = col
	_lab_n += 1

func _labels_update() -> void:
	if _lab_n == 0 and _lab_was == 0:
		return
	if _plates == null:
		_plates_layer = CanvasLayer.new()
		_plates_layer.name = "CourierNames"
		_plates_layer.layer = 2
		_plates_layer.follow_viewport_enabled = true
		add_child(_plates_layer)
		_plates = Plates.new()
		_plates.cl = self
		_plates_layer.add_child(_plates)
	if _lab_n > 0:
		_declutter()
	var on := _lab_n > 0 and is_visible_in_tree()    # a CanvasLayer does not inherit the world's visibility
	if _plates_layer.visible != on:
		_plates_layer.visible = on
	_lab_was = _lab_n
	_plates.queue_redraw()

## A label's screen box: baseline centre `at`, text `w` screen px wide, ui scale `k` (the outline ring included).
static func label_box_at(at: Vector2, w: float, k: float) -> Rect2:
	var top := float(PixelFont.ASCENT + 1) * k
	var h := top + float(PixelFont.SIZE - PixelFont.ASCENT) * k
	return Rect2(at.x - w * 0.5 - k, at.y - top, w + 2.0 * k, h)

## Lane letters-art (labels): how far (screen px, <= 0 = up) to move label `box` so it overlaps none of `avoid`
## (Rect2s, each kept LABEL_GAP px clear): 0 when it is clear already; else the label is lifted just over the
## blockers' tops (again while it lands on another one); NAN when that needs more than `max_up` px (leave it out).
static func label_shift(box: Rect2, avoid: Array, max_up: float) -> float:
	var dy := 0.0
	for _step in 8:
		var b := Rect2(box.position + Vector2(0.0, dy), box.size)
		var hit := false
		var top := 0.0
		for o in avoid:
			var r: Rect2 = o
			if r.grow(LABEL_GAP).intersects(b):
				var rt: float = r.position.y - LABEL_GAP
				if not hit or rt < top:
					top = rt
				hit = true
		if not hit:
			return dy
		dy = floorf(top - box.end.y)
		if -dy > max_up:
			return NAN
	return NAN

## phone-tables: how far (screen px, left or right) to slide label `box` so no panel in `panels` cuts it: 0 when none does,
## NAN when it needs more than half the label's width (its courier walks under the panel too) or would leave a window
## `view_w` px wide: leave it out.
static func label_slide(box: Rect2, panels: Array, view_w: float) -> float:
	var dx := 0.0
	for p: Rect2 in panels:
		var b := Rect2(box.position + Vector2(dx, 0.0), box.size)
		var g := p.grow(LABEL_GAP)
		if g.intersects(b):
			var left := floorf(g.position.x - b.end.x)
			var right := ceilf(g.end.x - b.position.x)
			dx += left if -left <= right else right
	if absf(dx) > box.size.x * 0.5 or (dx != 0.0 and (box.position.x + dx < 0.0 or box.end.x + dx > view_w)):
		return NAN
	return dx

## The panels at the side of a narrow window (waypoint_markers.panel_rects), none in a wide one.
func _panels() -> Array:
	var wm = main.get("wp_markers") if main != null else null
	return wm.panel_rects() if wm != null and is_instance_valid(wm) else []

## The world labels on screen now (viewport px): waypoint_markers' de-clutter boxes from its last redraw (the Home /
## waypoint names and distances, plus the minimap rect, dropped by the caller). Null when there are none.
func _world_label_boxes():
	if avoid_override != null:
		return avoid_override
	if main == null:
		return null
	var wm = main.get("wp_markers")
	if wm == null or not is_instance_valid(wm):
		return null
	if wm is CanvasLayer and not (wm as CanvasLayer).visible:
		return null
	return wm.get("_taken")

## Per frame with labels: lift each label clear of the world labels and the courier labels placed before it, or
## drop it (front to back in queue order). Keeps every drawn label's screen box in _lab_rect.
func _declutter() -> void:
	labels_nudged = 0
	labels_skipped = 0
	var k := float(GameTheme.ui_scale)
	var lim := float(PixelFont.size_for(GameTheme.ui_scale)) * 3.0   # label boxes only: not the minimap rect
	_avoid.clear()
	var src = _world_label_boxes()
	if src is Array:
		for o in src:
			if o is Rect2:
				var r: Rect2 = o
				if r.size.y <= lim:
					_avoid.append(r)
	var panels := _panels()
	var view_w: float = get_viewport_rect().size.x if is_inside_tree() else 1e6   # no viewport (headless tests)
	_avoid.append_array(panels)          # a label lifted off another one does not land on a panel
	var xf: Transform2D = _plates_layer.get_final_transform()
	var inv := xf.affine_inverse()
	var max_up := float(PixelFont.size_for(GameTheme.ui_scale)) * MAX_NUDGE_LINES
	if _lab_rect.size() < _lab_txt.size():
		_lab_rect.resize(_lab_txt.size())
	var keep := 0
	for i in _lab_n:
		var at: Vector2 = xf * _lab_pos[i]
		var box := label_box_at(at, _lab_w[i] * k, k)
		var dx := label_slide(box, panels, view_w)
		if is_nan(dx):
			labels_skipped += 1
			continue
		box.position.x += dx
		var dy := label_shift(box, _avoid, max_up)
		if is_nan(dy):
			labels_skipped += 1
			continue
		if dy != 0.0:
			labels_nudged += 1
			box.position.y += dy
		if dx != 0.0 or dy != 0.0:
			_lab_pos[i] = inv * (at + Vector2(dx, dy))
		_avoid.append(box)
		if keep != i:
			_lab_txt[keep] = _lab_txt[i]
			_lab_w[keep] = _lab_w[i]
			_lab_pos[keep] = _lab_pos[i]
			_lab_col[keep] = _lab_col[i]
		_lab_rect[keep] = box
		keep += 1
	_lab_n = keep

## Plates._draw: the queued labels, outlined pixel font at a fixed screen size (like the hero name plates).
func _draw_labels(ci: CanvasItem) -> void:
	if _lab_n == 0:
		return
	var s := GameTheme.ui_scale
	var inv := 1.0 / maxf(zoom, 0.01)
	var fs := PixelFont.size_for(s)
	var font := PixelFont.get_font_outlined()
	for i in _lab_n:
		ci.draw_set_transform(_lab_pos[i], 0.0, Vector2(inv, inv))
		ci.draw_string(font, Vector2(-_lab_w[i] * s * 0.5, 0.0), String(_lab_txt[i]), HORIZONTAL_ALIGNMENT_LEFT, -1, fs, _lab_col[i])
	ci.draw_set_transform(Vector2.ZERO)

# --- Hover card ---------------------------------------------------------------------------------------

func _make_hover() -> void:
	_hover_layer = CanvasLayer.new()
	_hover_layer.name = "CourierHover"
	_hover_layer.layer = HOVER_LAYER
	_hover_layer.visible = false
	add_child(_hover_layer)
	var root := Control.new()
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	GameTheme.apply(root)
	_hover_layer.add_child(root)
	_hover_box = PanelContainer.new()
	_hover_box.theme_type_variation = &"GameTooltip"
	_hover_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(_hover_box)
	_hover_label = Label.new()
	GameTheme.set_font(_hover_label, 1)
	_hover_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_hover_box.add_child(_hover_label)

## Per frame while couriers are drawn: the courier under the mouse (front-most = lowest feet) gets the card.
func _update_hover() -> void:
	if _live.is_empty() and (_rides == null or _rides.live.is_empty()):
		if _hover_layer != null and _hover_layer.visible:
			_hover_layer.visible = false
		_hover_id = -1
		return
	var vp := get_viewport()
	var scr := Vector2.ZERO
	var mp := mouse_local
	if mouse_local != Vector2.INF:
		scr = get_global_transform_with_canvas() * mouse_local
	else:
		if main != null and main.mouse_override != null:
			scr = main.mouse_override
		elif vp != null:
			scr = vp.get_mouse_position()
		else:                        # not in a viewport (headless tests): nothing under the mouse
			if _hover_layer != null:
				_hover_layer.visible = false
			_hover_id = -1
			return
		mp = get_global_transform_with_canvas().affine_inverse() * scr
	var hit = null                   # Walker or Ride (both carry hkey); the front-most wins, an airborne plane first
	var hit_c: Dictionary = {}
	var best := -INF
	var fogged: bool = main != null and main.has_method(&"fog_hides_at") and main.fog_hides_at(scr)   # lane world-fog
	if not fogged and (mouse_local != Vector2.INF or (vp != null and vp.get_visible_rect().has_point(scr))):
		for k in _live:
			var w: Walker = _live[k]
			var d := mp - w.node.position
			d.x *= w.node.scale.x
			if HIT.has_point(d) and (hit == null or w.node.position.y > best):
				hit = w
				hit_c = w.c
				best = w.node.position.y
		if _rides != null:
			for k in _rides.live:
				var r: Ride = _rides.live[k]
				if not Rides.hits(r, mp):
					continue
				var score := r.node.position.y + r.alt + (1.0e9 if r.air and r.alt > 0.0 else 0.0)
				if hit == null or score > best:
					hit = r
					hit_c = r.data
					best = score
	var id := -1 if hit == null else int(hit_c.id)
	if _hover_layer == null:
		if hit == null:              # the card's Controls are built on the first hover, not on the first courier
			_hover_id = -1
			return
		_make_hover()
	if hit != null:
		var c := hit_c
		var key := int(c.leg) * 4 + (2 if bool(c.get("lost", false)) else 0) + (1 if int(c.get("n", 0)) > 0 else 0) + me * 8
		if id != _hover_id or key != hit.hkey:
			hit.hkey = key
			GameTheme.set_note(_hover_label, "\n".join(hover_lines(sim, c, me)))
	_hover_id = id
	var on := id >= 0
	if _hover_layer.visible != on:
		_hover_layer.visible = on
	if on:
		var view: Vector2 = vp.get_visible_rect().size if vp != null else Vector2(1e6, 1e6)   # no viewport (headless tests)
		GameTheme.place_note(_hover_box, scr, view)

## The card shown now ("" when hidden). Tests / tools.
func hover_text() -> String:
	return GameTheme.note_text(_hover_label) if hover_shown() else ""

func hover_shown() -> bool:
	return _hover_layer != null and _hover_layer.visible and _hover_id >= 0

# --- Pool ---------------------------------------------------------------------------------------------

## The courier sprite set (colour-free: banners are per sender, in _banner_pair) and its texture names, once.
func _build_art() -> void:
	var t0 := Time.get_ticks_usec()
	_art = Sink.new()
	CourierArt.build(_art)
	for e in 2:
		for f in CourierArt.FRAMES:
			_k_body.append("courier/body/%d/%d" % [e, f])
			_k_tabard.append("courier/tabard/%d/%d" % [e, f])
	for f in CourierArt.FRAMES:
		_k_bundle.append("courier/bundle/%d" % f)
	art_usec = Time.get_ticks_usec() - t0

func _take() -> Walker:
	if _art == null:
		_build_art()
	_ghost_root()
	if not _free.is_empty():
		return _free.pop_back()
	var w := Walker.new()
	w.node = Node2D.new()
	w.node.name = "Courier_%d" % _all.size()
	ysort.add_child(w.node)
	w.ghost = Node2D.new()
	_ghosts.add_child(w.ghost)
	for i in 4:
		w.sp.append(_sprite(w.node))
		w.gp.append(_sprite(w.ghost))
	var bo := Vector2(CourierArt.BANNER_FOOT) - Vector2(CourierArt.BANNER_W - 1, CourierArt.BANNER_H - 1)
	(w.sp[0] as Sprite2D).offset = bo
	(w.gp[0] as Sprite2D).offset = bo
	w.sh = _shadow()
	_all.append(w)
	return w

## The x-ray parent (walkers' and boats' ghosts), made once.
func _ghost_root() -> void:
	if _ghosts == null:
		_ghosts = Node2D.new()
		_ghosts.name = "CourierXray"
		_ghosts.z_index = GHOST_Z
		_ghosts.modulate = Color(1.0, 1.0, 1.0, GHOST_ALPHA)
		add_child(_ghosts)

func _sprite(parent: Node2D) -> Sprite2D:
	var sp := Sprite2D.new()
	sp.centered = false
	parent.add_child(sp)
	return sp

func _shadow() -> Sprite2D:
	var sp := Sprite2D.new()
	sp.centered = false
	if _shared == null:
		_shared = Art.get_set()
	for name: String in ["caravan/shadow/s", "shadow/s"]:
		if _shared != null and _shared.has(name):
			sp.texture = _shared.tex(name)
			sp.offset = -Vector2(_shared.origin(name))
			break
	sp.visible = false
	add_child(sp)
	move_child(sp, 0)                   # under the x-ray copies
	return sp

## Hide and pool the couriers not placed this frame.
func _sweep() -> void:
	var gone: Array = []
	for id in _live:
		if (_live[id] as Walker).stamp != _frame:
			gone.append(id)
	for id in gone:
		_release(_live[id])
		_live.erase(id)

func _release(w: Walker) -> void:
	w.node.visible = false
	w.ghost.visible = false
	w.sh.visible = false
	w.last = Vector2.INF
	w.look = -1
	w.flap = -1
	w.hkey = -1
	w.c = {}
	_free.append(w)
