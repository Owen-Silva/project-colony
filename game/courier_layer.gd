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
##   - a world label "Courier · Sam's colony" in the sender's colour (the hero name plates' rules: outlined
##     pixel font at a fixed screen size, CanvasLayer 2 following the viewport).
##   - an x-ray ghost: a faint copy of the courier drawn above the y-sorted world (z GHOST_Z), so a courier
##     walking under canopies or behind houses still shows through them; unoccluded it blends to itself.
##   - a hover card: "Courier from Sam's colony", "carrying a letter (+ a gift)" / "Courier walking home" /
##     "letter lost"; ONLY the sender or the recipient also reads where it goes ("to Jake's colony"). The
##     letter text is never shown.
## Fog: my own couriers always show; anyone else's only on my LIVE vision (MeView.sees_live: the rule for other
## players' walking units). x wraps east-west (nearest copy to the camera, like caravan_layer).
## Cost: no letters object or no courier and nothing on screen = one property read and two compares per frame
## (no nodes made until the first courier). With couriers: per courier one courier_pos (as caravan_layer's
## pos_of) and a rect test; node work only for couriers in view; walkers, label plates and textures pooled.

const Defs = preload("res://sim/defs.gd")
const Art = preload("res://game/art/art.gd")
const CourierArt = preload("res://game/art/courier_art.gd")
const MeView = preload("res://game/me_view.gd")
const PixelFont = preload("res://ui/theme/pixel_font.gd")
const GameTheme = preload("res://ui/game_theme.gd")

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

## The world label over a courier: "Courier · Sam's colony".
static func label_text(s, pid: int) -> String:
	return PREFIX + colony_name(s, pid)

## The hover card's lines for courier `c` as seen by player `me`. Where it goes ("to Jake's colony") only for
## its sender or its recipient; never the letter's text.
static func hover_lines(s, c: Dictionary, viewer: int) -> PackedStringArray:
	var out := PackedStringArray()
	var from := int(c.get("pid", 0))
	var to := int(c.get("to", 0))
	var private := viewer == from or viewer == to
	var gift := int(c.get("n", 0)) > 0
	out.append("Courier from " + colony_name(s, from))
	if bool(c.get("lost", false)):
		out.append("Courier walking home")
		out.append("letter lost")
		if private:
			out.append("to " + colony_name(s, to))
	elif int(c.get("leg", 0)) == 0:
		out.append("carrying a letter + a gift" if gift else "carrying a letter")
		if private:
			out.append("to " + colony_name(s, to))
	else:
		out.append("Courier walking home + a gift" if gift else "Courier walking home")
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

var _art = null                    # courier sprites: {tex, org} (built on the first courier)
var _shared = null                 # the shared Art set (shadows)
var _tex := {}                     # banner textures: "rrggbb/f" -> Texture2D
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
var _lab_n := 0
var _lab_was := 0
var _names := {}                   # pid -> [source name, label text, width]
var _hover_layer: CanvasLayer
var _hover_box: PanelContainer
var _hover_label: Label
var _hover_id := -1
var _hover_at := Vector2.INF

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
	if (lt == null or lt.couriers.is_empty()) and _live.is_empty() and _lab_was == 0:
		return
	var t0 := Time.get_ticks_usec()
	alpha = p_alpha
	work_frames += 1
	_frame += 1
	couriers_shown = 0
	_lab_n = 0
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
			_show(c, Vector2(nx - origin_x, p.y * TPX - origin_y).round(), int(pr[1]))
	_sweep()
	_labels_update()
	_update_hover()
	last_usec = Time.get_ticks_usec() - t0
	worst_usec = maxi(worst_usec, last_usec)

## New game / load: drop every courier.
func reset() -> void:
	for id in _live.keys():
		_release(_live[id])
	_live.clear()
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

## Is courier `id` drawn this frame (tests)?
func shown(id: int) -> bool:
	return _live.has(id)

## The walker node of courier `id` (tests / shot tools), or null.
func node_of(id: int) -> Node2D:
	return (_live[id] as Walker).node if _live.has(id) else null

# --- Couriers -----------------------------------------------------------------------------------------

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
		w.flap = -1
	var e := 1 if int(c.leg) == 0 and not bool(c.get("lost", false)) else 0
	var f := int(w.dist / STRIDE) % CourierArt.FRAMES
	var gift := int(c.get("n", 0)) > 0
	var look := e * 4 + f + (8 if gift else 0)
	if look != w.look:
		w.look = look
		_skin(w, 2, "courier/body/%d/%d" % [e, f])
		_skin(w, 3, "courier/tabard/%d/%d" % [e, f])
		if gift:
			_skin(w, 1, "courier/bundle/%d" % f)
		(w.sp[1] as Sprite2D).visible = gift
		(w.gp[1] as Sprite2D).visible = gift
	var fl := int(w.dist / FLAP) % 2
	if fl != w.flap:
		w.flap = fl
		var bt := _banner_tex(w.tint, fl)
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

## The sender's banner for colour `tint`, flap frame f; built once per colour.
func _banner_tex(tint: Color, f: int) -> Texture2D:
	var key := "%s/%d" % [tint.to_html(false), f]
	var t: Texture2D = _tex.get(key)
	if t == null:
		t = ImageTexture.create_from_image(CourierArt.banner(tint, f))
		_tex[key] = t
	return t

# --- Labels -------------------------------------------------------------------------------------------

## Queue "Courier · Sam's colony" over a courier's feet. Text and width are rebuilt only when the name changes.
func _plate(pid: int, foot: Vector2, col: Color) -> void:
	var nm := ""
	if pid >= 0 and pid < sim.players.size():
		nm = String(sim.players[pid].name)
	var rec: Array = _names.get(pid, [])
	if rec.is_empty() or String(rec[0]) != nm:
		var txt := label_text(sim, pid)
		rec = [nm, txt, float(PixelFont.text_width(txt))]
		_names[pid] = rec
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
	var on := _lab_n > 0 and is_visible_in_tree()    # a CanvasLayer does not inherit the world's visibility
	if _plates_layer.visible != on:
		_plates_layer.visible = on
	_lab_was = _lab_n
	_plates.queue_redraw()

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
	if _live.is_empty():
		if _hover_layer != null and _hover_layer.visible:
			_hover_layer.visible = false
		_hover_id = -1
		return
	if _hover_layer == null:
		_make_hover()
	var vp := get_viewport()
	var scr := Vector2.ZERO
	var mp := mouse_local
	if mouse_local != Vector2.INF:
		scr = get_global_transform_with_canvas() * mouse_local
	else:
		scr = main.mouse_override if main != null and main.mouse_override != null else vp.get_mouse_position()
		mp = get_global_transform_with_canvas().affine_inverse() * scr
	var hit: Walker = null
	if mouse_local != Vector2.INF or vp.get_visible_rect().has_point(scr):
		for k in _live:
			var w: Walker = _live[k]
			var d := mp - w.node.position
			d.x *= w.node.scale.x
			if HIT.has_point(d) and (hit == null or w.node.position.y > hit.node.position.y):
				hit = w
	var id := -1 if hit == null else int(hit.c.id)
	if hit != null:
		var c := hit.c
		var key := int(c.leg) * 4 + (2 if bool(c.get("lost", false)) else 0) + (1 if int(c.get("n", 0)) > 0 else 0) + me * 8
		if id != _hover_id or key != hit.hkey:
			hit.hkey = key
			_hover_label.text = "\n".join(hover_lines(sim, c, me))
			_hover_box.reset_size()
			_hover_at = Vector2.INF
	_hover_id = id
	var on := id >= 0
	if _hover_layer.visible != on:
		_hover_layer.visible = on
	if on and scr != _hover_at:
		_hover_at = scr
		_hover_box.position = _hover_pos(scr, _hover_box.size, vp.get_visible_rect().size)

## Above-right of the cursor, below it near the top, kept on screen (civ_layer's hover note placement).
static func _hover_pos(at: Vector2, sz: Vector2, view: Vector2) -> Vector2:
	var m := GameTheme.px(2)
	var p := at + Vector2(GameTheme.px(9), -sz.y - GameTheme.px(5))
	if p.y < m:
		p.y = at.y + GameTheme.px(12)
	p.x = clampf(p.x, m, maxf(m, view.x - sz.x - m))
	p.y = clampf(p.y, m, maxf(m, view.y - sz.y - m))
	return p.round()

## The card shown now ("" when hidden). Tests / tools.
func hover_text() -> String:
	return _hover_label.text if hover_shown() else ""

func hover_shown() -> bool:
	return _hover_layer != null and _hover_layer.visible and _hover_id >= 0

# --- Pool ---------------------------------------------------------------------------------------------

func _take() -> Walker:
	if _art == null:
		_art = Sink.new()
		CourierArt.build(_art)
	if _ghosts == null:
		_ghosts = Node2D.new()
		_ghosts.name = "CourierXray"
		_ghosts.z_index = GHOST_Z
		_ghosts.modulate = Color(1.0, 1.0, 1.0, GHOST_ALPHA)
		add_child(_ghosts)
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
