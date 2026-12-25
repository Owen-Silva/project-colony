extends Node2D
## LV-E (v0.2.4 building levels): tall buildings never hide what matters (research section 6). A level sprite is
## "tall" when its art rises more than TALL px above its lot's back edge (game/art/levels_atlas.gd `tall`).
##
## Fade: a tall building with a fade point behind it (the hero, the cursor's tile, the
## placement ghost, the area being dragged, `extra`, and at >= 1x the `people` colonists nearest the screen centre that
## a tower hides) turns see-through in an oval around that point (game/art/tall_fade.gdshader). The shader takes
## MAX_PTS points, so people go last and only into the free places: a crowd never costs the cursor, the ghost or a
## selection its hole (towers-t3). Only fading buildings carry a material: STEPS shared ShaderMaterials, one per fade
## amount, eased over EASE s by swapping the material, so every other sprite keeps batching.
## Cut-away: every tall building is drawn cut down to TALL px above its lot's back edge, with a lid on the cut, so
## the streets between towers show. It is on by itself while a building is being placed or an area dragged. The
## manual toggle is toggle_cut() / set_cut(on): command mode's U key and its "Cut-away U" button
## (game/command_mode.gd toggle_cut, v0.2.4 wire) are its only callers.
## View only. Owned by game/levels_view.gd (child of game/colony_view.gd; update() runs once a frame after the
## building pass).

const Defs = preload("res://sim/defs.gd")
const P = preload("res://game/art/palette.gd")
const SHADER = preload("res://game/art/tall_fade.gdshader")
const TPX := Defs.TILE_PX
const STEPS := 4
const EASE := 0.15            # s from clear to fully faded
const MAX_PTS := 16
const TALL := 48              # art px above the lot's back edge; taller = tall (fades, is cut)
const PEOPLE := 8             # hidden colonists nearest the screen centre that fade towers (>= 1x zoom)
const PEOPLE_LOOK := 48       # colonists nearest the centre looked at for that (bounds the frame's work in a crowd)
const PEOPLE_RANGE := 420.0   # px from the screen centre
const LID := 8                # lid depth px (the cut's top face)

var mats: Array = []          # STEPS ShaderMaterials, amount (i + 1) / STEPS
var extra: Array = []         # more fade points (canvas px Vector4: centre x, foot y, radius x, radius y), e.g. selection
var stand_ins: Array = []     # more people-sized points, only from the bench (game/main.gd rewrites extra every frame)
var people := PEOPLE          # colonists that may take a fade point (the bench tries others)
var enabled := true           # false: no fade, no cut (before/after shots)
var cut_on := false           # the cut-away view, toggled by hand
var cut_auto := false         # on by itself while placing / dragging an area
var pts := PackedVector4Array()
var fading := 0               # tall buildings with a material this frame (tests, bench)
var cut_count := 0            # tall buildings drawn cut (tests, bench)
var _f := {}                  # building id -> fade amount 0..1
var _last := PackedVector4Array()
var _lids := {}               # "sprite@cut row" -> Vector2i(first, last solid px there): a town of towers cuts without a pixel scan each

var probe = null              # bench only (--bench-sprites): see game/colony_view.gd

func _init() -> void:
	for i in STEPS:
		var m := ShaderMaterial.new()
		m.shader = SHADER
		m.set_shader_parameter("amount", float(i + 1) / float(STEPS))
		mats.append(m)

func clear() -> void:
	_f.clear()
	fading = 0
	cut_count = 0

func forget(id: int) -> void:
	_f.erase(id)

func cut_shown() -> bool:
	return enabled and (cut_on or cut_auto)

func toggle_cut() -> void:
	cut_on = not cut_on

func set_cut(on: bool) -> void:
	cut_on = on


## The running game (game/main.gd), null in tests that only have a view.
func main_scene():
	return get_tree().current_scene if is_inside_tree() else null

func _command():
	var m = main_scene()
	return m.command if m != null and "command" in m else null

## Once a frame (game/levels_view.gd end()): lv = the view's TALL level entries (id -> entry; e.box = the sprite round
## its foot, e.gbox = the same on the canvas), view = game/colony_view.gd.
func update(delta: float, lv: Dictionary, view) -> void:
	var cmd = _command()
	cut_auto = view.ghost_kind != "" or (cmd != null and bool(cmd.get("_area_on")))
	var cut := cut_shown()
	if lv.is_empty():
		fading = 0
		cut_count = 0
		return
	if not cut and enabled:
		_gather(view, cmd, lv)
	else:
		pts.resize(0)
	if probe != null:
		probe.mark("fade_people")
	_push()
	if probe != null:
		probe.mark("fade_push")
	if not cut and cut_count == 0 and _f.is_empty() and pts.is_empty():
		fading = 0                 # nothing to fade and nothing left over
		return
	var reach := Rect2()           # round every fade point: most towers miss it, one test each
	for i in pts.size():
		var q := Rect2(pts[i].x - pts[i].z, pts[i].y - 2.0 * pts[i].w, 2.0 * pts[i].z, 2.0 * pts[i].w)
		reach = q if i == 0 else reach.merge(q)
	var was_cut := cut_count > 0
	fading = 0
	cut_count = 0
	for id in lv:
		var e: Dictionary = lv[id]
		if not cut and not was_cut and not _f.has(id) and not reach.intersects(e.gbox):
			continue                 # whole, clear and nowhere near a fade point
		var s: Sprite2D = e.s
		if s == null or not is_instance_valid(s):
			continue
		if cut or was_cut:
			_cut(view, e, s, cut)
		if e.cut != null:
			cut_count += 1
		var tgt := 0.0
		if not cut and not pts.is_empty() and s.visible:
			var foot := s.global_position
			var bx: Rect2 = e.box
			var r := Rect2(foot + bx.position, bx.size)
			if r.intersects(reach):
				for p in pts:
					if p.y < foot.y - 1.0 and r.intersects(Rect2(p.x - p.z, p.y - 2.0 * p.w, 2.0 * p.z, 2.0 * p.w)):
						tgt = 1.0
						break
		var f := float(_f.get(id, 0.0))
		if f != tgt:
			f = move_toward(f, tgt, delta / EASE) if delta > 0.0 else tgt
			if f <= 0.0:
				_f.erase(id)
			else:
				_f[id] = f
		var m = null if f <= 0.0 else mats[clampi(ceili(f * STEPS) - 1, 0, STEPS - 1)]
		if s.material != m:
			s.material = m
		if m != null:
			fading += 1

## The fade points this frame (canvas px): hero, cursor tile, ghost, area, extra, then hidden colonists in what is left.
func _gather(view, cmd, lv: Dictionary) -> void:
	var out: Array = []
	var h: Node2D = view.hero_node
	if h != null and h.visible and h.is_inside_tree():
		out.append(Vector4(h.global_position.x, h.global_position.y, 11.0, 15.0))
	var vp := get_viewport()
	if probe != null:
		probe.mark("fade_hero")
	if vp != null:
		var mp := get_global_mouse_position()
		if vp.get_visible_rect().has_point(vp.get_mouse_position()):
			var lp: Vector2 = view.to_local(mp)
			var t := Vector2(floorf((lp.x + view.origin.x) / TPX), floorf((lp.y + view.origin.y) / TPX))
			var tl: Vector2 = view.to_global(view._tile_pos(int(t.x), int(t.y)))
			out.append(Vector4(tl.x + TPX * 0.5, tl.y + TPX * 0.5 + 10.0, 12.0, 12.0))
	if probe != null:
		probe.mark("fade_mouse")
	if view.ghost_kind != "":
		var d: Dictionary = Defs.bdef(view.ghost_kind)
		var sz := Vector2(d.get("size", Vector2i(1, 1))) * TPX
		var gp: Vector2 = view.to_global(view._tile_pos(view.ghost_tile.x, view.ghost_tile.y))
		out.append(Vector4(gp.x + sz.x * 0.5, gp.y + sz.y, sz.x * 0.5 + 6.0, sz.y * 0.5 + 6.0))
	if cmd != null and bool(cmd.get("_area_on")):
		var a: Vector2i = cmd.get("_area_from")
		var b: Vector2i = cmd.get("_area_to")
		var lo := Vector2i(mini(a.x, b.x), mini(a.y, b.y))
		var hi := Vector2i(maxi(a.x, b.x) + 1, maxi(a.y, b.y) + 1)
		var p0: Vector2 = view.to_global(view._tile_pos(lo.x, lo.y))
		var sz := Vector2(hi - lo) * TPX
		out.append(Vector4(p0.x + sz.x * 0.5, p0.y + sz.y, sz.x * 0.5, sz.y * 0.5))
	for p in extra:
		out.append(p)
	for p in stand_ins:
		out.append(p)
	if vp != null and float(view.zoom) >= 1.0:
		_people(view, lv, get_canvas_transform().affine_inverse() * (vp.get_visible_rect().size * 0.5), out)
	pts.resize(mini(out.size(), MAX_PTS))
	for i in pts.size():
		var v: Vector4 = out[i]
		pts[i] = Vector4(roundf(v.x), roundf(v.y), v.z, v.w)

## Colonists a tower hides, nearest the screen centre cc first, at most `people` and only while places are left. One in
## the open takes none: the next hidden one gets it.
func _people(view, lv: Dictionary, cc: Vector2, out: Array) -> void:
	var room := mini(people, MAX_PTS - out.size())
	if room <= 0:
		return
	var span := Rect2(cc, Vector2.ZERO).grow(PEOPLE_RANGE)
	var boxes: Array[Rect2] = []
	for id in lv:
		var gb: Rect2 = lv[id].gbox
		if gb.intersects(span):
			boxes.append(gb)
	if boxes.is_empty():
		return
	var near: Array = []
	var r2 := PEOPLE_RANGE * PEOPLE_RANGE
	for id in view._ags:
		var n: Node2D = view._ags[id].n
		if n == null or not n.visible:
			continue
		var p := n.global_position
		var d := p.distance_squared_to(cc)
		if d < r2:
			near.append([d, p])
	near.sort()
	for i in mini(near.size(), PEOPLE_LOOK):
		var p: Vector2 = near[i][1]
		var body := Rect2(p.x - 10.0, p.y - 26.0, 20.0, 26.0)
		for gb in boxes:
			if body.intersects(gb) and p.y < gb.end.y - 3.0:   # the sprite ends 2 px under its foot
				out.append(Vector4(p.x, p.y, 10.0, 13.0))
				room -= 1
				break
		if room <= 0:
			return

func _push() -> void:
	if pts == _last:
		return
	_last = pts.duplicate()
	var a := pts.duplicate()
	a.resize(MAX_PTS)
	for m in mats:
		m.set_shader_parameter("pts", a)
		m.set_shader_parameter("n", pts.size())

## Cut a tall sprite down to TALL px above its lot's back edge (cut) or draw it whole again (not cut). e.cut = the
## image row the cut starts at (null = whole); the lid is a child of the sprite, freed with it.
func _cut(view, e: Dictionary, s: Sprite2D, cut: bool) -> void:
	if not cut:
		if e.cut != null:
			var o: Vector2i = view.art.origin(String(e.key))
			s.region_enabled = false
			s.offset = -Vector2(o)
			var lid = s.get_node_or_null("Lid")
			if lid != null:
				lid.queue_free()
				s.remove_child(lid)
			e.cut = null
		return
	if e.cut != null:
		return
	var key := String(e.key)
	var o: Vector2i = view.art.origin(key)
	var im: Image = view.art.images.get(key)
	if im == null:
		return
	var dp := int(e.get("dp", 3 * TPX))
	var top := maxi(0, o.y - (dp - 1) - TALL)
	if top <= 0:
		return
	s.region_enabled = true
	s.region_rect = Rect2(0, top, im.get_width(), im.get_height() - top)
	s.offset = Vector2(-o.x, -o.y + top)
	var ck := "%s@%d" % [key, top]
	if not _lids.has(ck):
		var span := Vector2i(-1, -1)
		for x in im.get_width():
			if im.get_pixel(x, top).a > 0.5:
				if span.x < 0:
					span.x = x
				span.y = x
		_lids[ck] = span
	var x0: int = _lids[ck].x
	var x1: int = _lids[ck].y
	if x0 >= 0:
		var lid := Lid.new()
		lid.name = "Lid"
		lid.rect = Rect2(x0 - o.x, top - o.y - LID, x1 - x0 + 1, LID + 1)
		s.add_child(lid)
	e.cut = top

## The top face of a cut tower: a light slab with an INK rim, so the cut reads as a floor plate, not a glitch.
class Lid extends Node2D:
	var rect := Rect2()

	func _draw() -> void:
		var r := rect
		draw_rect(r, P.INK)
		draw_rect(r.grow(-1), P.CONCRETE[3])
		draw_rect(Rect2(r.position + Vector2(1, 1), Vector2(r.size.x - 2, 1)), P.CONCRETE[4])
		draw_rect(Rect2(r.position + Vector2(1, r.size.y - 3), Vector2(r.size.x - 2, 1)), P.CONCRETE[2])
		var x := r.position.x + 5
		while x < r.end.x - 4:
			draw_rect(Rect2(x, r.position.y + 3, 2, r.size.y - 6), P.CONCRETE[2])
			x += 12
