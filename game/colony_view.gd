extends Node2D
## Draws the colony with the art atlas: buildings + construction sites (sprites with shadows), the
## campfire flame and embers, mill sails, ranch sheep in the pen (one per head of the herd), colonists
## (walk / chop / carry / idle by task, downed, cold), the hero (idle / walk / attack), creatures (sheep,
## night stalker), ambient life (butterflies, falling leaves, embers). Sprites live in the world's shared
## y-sort parent (`ysort`) so they sort against trees and each other by their foot point; shadows go in
## `shadows` (under every y-sorted thing). This node's own _draw is the overlay on top: build/supply bars,
## health bars, the hero's gather bar and swing arc, the selection, work radius and the placement ghost.
## Visual only: reads the sim, never writes it. Positions are against the floating origin and drawn at
## the copy of each wrapped x that is nearest the camera (seam-safe). Nodes are pooled by sim id.

const Defs = preload("res://sim/defs.gd")
const Art = preload("res://game/art/art.gd")
const Ambient = preload("res://game/art/ambient.gd")
const IndustryView = preload("res://game/industry_view.gd")
const TPX := Defs.TILE_PX
const SUB_PER_PX := Defs.SUB / Defs.TILE_PX
const WPX := float(Defs.WORLD_W * Defs.TILE_PX)
const PEN_DEFAULT := Rect2(10, 44, 76, 44)   # ranch pen interior (art px from the footprint's top-left); buildings.gd RANCH_PEN wins
const PEN_MAX_SHOWN := 12
const HEAVY_LOADS := [Defs.Res.LOGS, Defs.Res.STONE, Defs.Res.IRON_ORE, Defs.Res.COAL, Defs.Res.CUT_STONE, Defs.Res.IRON]   # = ground_items_layer HEAVY
const CHILD_SHADOW := 0.62   # lane families: a child's ground shadow scale

var sim
var origin := Vector2.ZERO       # floating origin (px), same as the chunk renderer's
var cam_ux := 0.0                # camera centre x in unwrapped world px
var alpha := 1.0                 # interpolation between the last two ticks
var zoom := 2.0
var ghost_kind := ""
var ghost_tile := Vector2i.ZERO
var ghost_ok := false
var selected_id := 0
var hero_pos := Vector2.ZERO     # hero position (local px), set by main every frame
var hero_face := Vector2.RIGHT   # last direction the hero moved/aimed (swing arc, facing)
var objects                      # game/object_layer.gd (falling-leaf sources) or null
var industry                     # game/industry_view.gd: stage 3 FX, power wires, sim.fx (made in attach)

var art
var hero_node: AnimatedSprite2D
var ysort: Node2D
var shadows: Node2D
var ambient
var _hero_shadow: Sprite2D
var _bld := {}                   # building id -> {"s": Sprite2D, "sh": Sprite2D, "key": String, "fx": Array}
var _ags := {}                   # agent id -> {"n": AnimatedSprite2D, "sh": Sprite2D, "ico": Sprite2D, "last": Vector2}
var _crs := {}                   # creature id -> {"n": AnimatedSprite2D, "sh": Sprite2D, "last": Vector2}
var _amb_t := 0.0
var _amb_anchor := Vector2.INF   # unwrapped world px the ambient node's local (0,0) stands for
var _mill_hub = null             # Vector2i from buildings.gd MILL_HUB (art lane) or null
var _pen := PEN_DEFAULT
var _seen := {}
var _hero_left := false

func _init() -> void:
	art = Art.get_set()
	hero_node = _anim("hero", "idle")
	_hero_shadow = art.make_sprite("shadow/m")
	var consts: Dictionary = load("res://game/art/recipes/buildings.gd").get_script_constant_map()
	if consts.has("MILL_HUB") and art.has("fx/mill_sails"):
		_mill_hub = consts["MILL_HUB"]
	if consts.has("RANCH_PEN"):
		_pen = Rect2(consts["RANCH_PEN"])

## Wire the shared world layers (main): sprites go into `p_ysort`, shadows into `p_shadows`,
## ambient life into `p_ambient_parent` (above the y-sorted world, under this overlay).
func attach(p_ysort: Node2D, p_shadows: Node2D, p_ambient_parent: Node2D) -> void:
	ysort = p_ysort
	shadows = p_shadows
	ysort.add_child(hero_node)
	shadows.add_child(_hero_shadow)
	ambient = Ambient.new()
	ambient.setup(art, 11)
	p_ambient_parent.add_child(ambient)
	industry = IndustryView.new()
	industry.setup(self)
	add_child(industry)

## Drop every pooled sprite (new game / load: sim ids start over).
func reset() -> void:
	for id in _bld.keys():
		_free_building(id)
	for id in _ags.keys():
		_free_entry(_ags, id)
	for id in _crs.keys():
		_free_entry(_crs, id)
	_amb_anchor = Vector2.INF
	if industry != null:
		industry.reset()

func set_zoom(z: float) -> void:
	zoom = z

## Unwrapped px nearest the camera for a wrapped world px x.
func near_x(wx: float) -> float:
	var d := fposmod(wx - fposmod(cam_ux, WPX) + WPX * 0.5, WPX) - WPX * 0.5
	return cam_ux + d

func _tile_pos(tx: int, ty: int) -> Vector2:
	return Vector2(near_x(float(tx * TPX)) - origin.x, float(ty * TPX) - origin.y)

# --- Sprite helpers --------------------------------------------------------------------------------

func _anim(kind: String, start: String) -> AnimatedSprite2D:
	var n: AnimatedSprite2D = art.make_anim(kind, start)
	n.set_meta("kind", kind)
	return n

func _play(n: AnimatedSprite2D, a: String) -> void:
	if n.animation != a and n.sprite_frames.has_animation(a):
		n.play(a)

## Face left/right; flipping must also mirror the foot-point offset.
func _face(n: AnimatedSprite2D, left: bool) -> void:
	var key := StringName(String(n.animation) + ("<" if left else ">"))
	if n.get_meta("face", &"") == key:
		return                                   # unchanged since last frame (the common case)
	n.set_meta("face", key)
	var name := "%s/%s" % [n.get_meta("kind"), n.animation]
	if not art.has(name):
		return
	n.flip_h = left
	n.offset.x = -(art.size(name).x - art.origin(name).x) if left else -float(art.origin(name).x)

func _shadow(size: String) -> Sprite2D:
	var s: Sprite2D = art.make_sprite("shadow/" + size)
	shadows.add_child(s)
	return s

## Sprite name for a building (or its construction site).
func building_sprite_name(kind: String, done: bool) -> String:
	if done:
		return Art.building_sprite(kind)
	var sz: Vector2i = Defs.bdef(kind).size
	var site := "site/%dx%d" % [sz.x, sz.y]
	return site if art.has(site) else "site/2x2"

## Window-glass boxes of the finished lit buildings (art.windows), in canvas px, with the building kind:
## [[kind, Rect2], ...]. game/night_overlay.gd makes those pixels glow at night.
func lit_windows() -> Array:
	var out: Array = []
	if art == null:
		return out
	for id in _bld:
		var e: Dictionary = _bld[id]
		if e.s == null or not art.windows.has(e.key):
			continue
		var r: Rect2i = art.windows[e.key]
		out.append([String(e.key).trim_prefix("building/"), Rect2(e.s.global_position + Vector2(r.position), Vector2(r.size))])
	return out

## Foot point (local px) of a building: bottom centre of its footprint.
func _building_foot(b: Dictionary) -> Vector2:
	return _tile_pos(b.x, b.y) + Vector2(b.w * TPX * 0.5, b.h * TPX - 1)

# --- Frame -------------------------------------------------------------------------------------------

## Called by main every frame (before queue_redraw): moves/pools every sprite.
func update_sprites(delta: float) -> void:
	if sim == null or ysort == null:
		return
	var c = sim.colony
	_seen.clear()
	for b in c.buildings:
		_update_building(b)
	for id in _bld.keys():
		if not _seen.has(id):
			_free_building(id)
	_seen.clear()
	for a in c.agents:
		_update_agent(a)
	for id in _ags.keys():
		if not _seen.has(id):
			_free_entry(_ags, id)
	_seen.clear()
	for cr in sim.creatures.list:
		_update_creature(cr)
	for id in _crs.keys():
		if not _seen.has(id):
			_free_entry(_crs, id)
	if industry != null:
		industry.update(delta)
	_update_hero()
	_update_ambient(delta)
	_update_canopy_fade()

## Feed the trees' canopy fade: the hero, then (>= 1x zoom) the colonists closest to the hero within
## FADE_RANGE px, all as canvas-px foot points (the nodes are placed by their foot).
const FADE_RANGE := 260.0
func _update_canopy_fade() -> void:
	if objects == null or not objects.has_method("set_fade_points") or hero_node == null:
		return
	var hp := hero_node.global_position
	var pts: Array = [hp] if hero_node.visible else []
	if zoom >= 1.0:
		var near: Array = []
		for id in _ags:
			var n: Node2D = _ags[id].n
			var d := n.global_position.distance_squared_to(hp)
			if n.visible and d < FADE_RANGE * FADE_RANGE:
				near.append([d, n.global_position])
		near.sort_custom(func(a, b): return a[0] < b[0])
		for e in near:
			pts.append(e[1])
	objects.set_fade_points(pts)

func _update_building(b: Dictionary) -> void:
	_seen[b.id] = true
	var e: Dictionary = _bld.get(b.id, {})
	if e.is_empty() or e.done != b.done:
		if not e.is_empty():
			_free_building(b.id)
		var key := building_sprite_name(b.kind, b.done)
		e = {"key": key, "done": b.done, "s": null, "sh": null, "fx": [], "sheep": []}
		if art.has(key):
			e.s = art.make_sprite(key)
			ysort.add_child(e.s)
			if art.has(key + ".shadow"):
				e.sh = art.make_sprite(key + ".shadow")
				shadows.add_child(e.sh)
		if b.done and b.kind == "campfire" and art.has("fx/flame") and e.s != null:
			var f: AnimatedSprite2D = AnimatedSprite2D.new()
			f.sprite_frames = art.sprite_frames({"burn": "fx/flame"})
			f.centered = false
			f.offset = -Vector2(art.origin("fx/flame"))
			f.position = Vector2(0, -15)
			f.play("burn")
			e.s.add_child(f)
			e.fx.append(f)
		if b.done and b.kind == "mill" and _mill_hub != null and e.s != null:
			var m: AnimatedSprite2D = AnimatedSprite2D.new()
			m.sprite_frames = art.sprite_frames({"turn": "fx/mill_sails"})
			m.centered = false
			m.offset = -Vector2(art.origin("fx/mill_sails"))
			m.position = Vector2(_mill_hub)
			m.play("turn")
			e.s.add_child(m)
			e.fx.append(m)
		_bld[b.id] = e
	var foot := _building_foot(b)
	if e.s != null:
		e.s.position = foot
	if e.sh != null:
		e.sh.position = foot
	if b.kind == "ranch" and b.done:
		_update_pen(b, e, foot)

## Penned sheep: one sprite per head (up to PEN_MAX_SHOWN), placed on a stable jittered grid. They are
## children of the ranch sprite (drawn right after it): as y-sorted siblings they sorted BEHIND the ranch,
## whose foot line is the footprint's bottom edge, so the opaque pen floor hid the whole flock.
func _update_pen(b: Dictionary, e: Dictionary, foot: Vector2) -> void:
	var want := mini(int(b.get("herd", 0)), PEN_MAX_SHOWN)
	var flock: Array = e.sheep
	while flock.size() < want:
		var i := flock.size()
		var n := _anim("sheep", "graze" if i % 3 != 1 else "idle")
		n.speed_scale = 0.8 + 0.1 * (i % 4)
		n.frame = (i * 2) % 6
		e.s.add_child(n)
		_face(n, (b.id + i) % 2 == 0)
		flock.append(n)
	while flock.size() > want:
		(flock.pop_back() as Node).queue_free()
	var top_left := foot - Vector2(b.w * TPX * 0.5, b.h * TPX - 1)
	for i in flock.size():
		# rows of up to 4, spread over the whole pen (a small flock fills it instead of bunching at the barn)
		var rows := ceili(flock.size() / 4.0)
		var col := i % 4
		var row := i / 4
		var in_row := mini(4, flock.size() - row * 4)
		var h: int = (b.id * 7919 + i * 104729) % 1000
		var p := Vector2(_pen.position.x + 8 + (col + 0.5) * (_pen.size.x - 16) / in_row + (h % 7) - 3,
				_pen.position.y + 18 + (row + 0.5) * (_pen.size.y - 22) / rows + ((h / 10) % 5) - 2)
		(flock[i] as Node2D).position = (top_left + p).round() - foot   # local to the ranch sprite (at foot)

func _free_building(id: int) -> void:
	var e: Dictionary = _bld[id]
	if e.s != null:
		e.s.queue_free()
	if e.sh != null:
		e.sh.queue_free()
	for n in e.get("sheep", []):
		n.queue_free()
	_bld.erase(id)

func _free_entry(d: Dictionary, id: int) -> void:
	var e: Dictionary = d[id]
	e.n.queue_free()
	e.sh.queue_free()
	if e.has("ico") and e.ico != null:
		e.ico.queue_free()
	d.erase(id)

## Anim for a colonist by what it's doing.
static func colonist_anim(a: Dictionary, moving: bool) -> String:
	var k: String = a.task.get("k", "") if a.task is Dictionary else ""
	if moving:
		return "walk" if a.carry < 0 or (a.task is Dictionary and a.task.get("cart", false) and k == "haul") else "carry"   # lane hauling: cart pushers walk
	if a.task is Dictionary and a.task.get("w", false) and k != "shelter" and k != "wander":
		return "chop"
	return "idle"

func _update_agent(a: Dictionary) -> void:
	_seen[a.id] = true
	var e: Dictionary = _ags.get(a.id, {})
	if e.is_empty():
		e = {"n": _anim("colonist", "idle"), "sh": _shadow("m"), "ico": null, "last": Vector2.INF, "left": a.id % 2 == 0, "still": 0.0}
		ysort.add_child(e.n)
		_ags[a.id] = e
	var n: AnimatedSprite2D = e.n
	preload("res://game/art/family_art.gd").dress(art, n, a)   # lane families: child / elder look from a.ls (no-op unless it changed)
	var vis: bool = not a.inside
	n.visible = vis
	e.sh.visible = vis and not a.down
	if not vis:
		if e.ico != null:
			e.ico.visible = false
		return
	var p := _lerp_pos(a).round()
	var last: Vector2 = e.last
	var moving := last != Vector2.INF and p.distance_squared_to(last) > 0.01
	if last != Vector2.INF and absf(p.x - last.x) > 0.01:
		e.left = p.x < last.x
	e.last = p
	# hold "moving" for a few frames so walking doesn't flicker between ticks at high FPS
	e.still = 0.0 if moving else e.still + 1.0
	n.position = p
	e.sh.position = p
	var shs: float = CHILD_SHADOW if int(a.get("ls", 0)) == 1 else 1.0   # lane families: child-size shadow (ls 1 = Families.CHILD)
	if e.sh.scale.x != shs:
		e.sh.scale = Vector2(shs, shs)
	if a.down:
		_play(n, "idle")
		n.rotation = PI * 0.5
		n.modulate = Color(1.0, 0.6, 0.6)
	else:
		n.rotation = 0.0
		_play(n, colonist_anim(a, e.still < 6.0))
		n.modulate = Color(0.72, 0.86, 1.0) if a.cold > 0 else Color.WHITE
	_face(n, e.left)
	# goods other than logs ride above the head as their icon (the carry pose holds a log)
	var show_ico: bool = not a.down and a.carry >= 0 and not HEAVY_LOADS.has(a.carry)   # lane hauling: the pile layer draws heavy loads
	if show_ico:
		var icon: String = "icon/" + Defs.RES_NAMES[a.carry]
		if e.ico == null or e.ico.get_meta("icon", "") != icon:
			if e.ico != null:
				e.ico.queue_free()
			e.ico = art.make_sprite(icon) if art.has(icon) else null
			if e.ico != null:
				e.ico.set_meta("icon", icon)
				e.ico.offset = Vector2(-8, -8)
				e.ico.centered = false
				ysort.add_child(e.ico)
		if e.ico != null:
			e.ico.visible = true
			e.ico.position = p + Vector2(0, 0.5)          # sorts just in front of its carrier
			e.ico.offset = Vector2(-8, -48)
	elif e.ico != null:
		e.ico.visible = false

func _update_creature(cr: Dictionary) -> void:
	_seen[cr.id] = true
	var stalker: bool = cr.k == Defs.Creature.STALKER
	var e: Dictionary = _crs.get(cr.id, {})
	if e.is_empty():
		e = {"n": _anim("stalker" if stalker else "sheep", "idle"), "sh": _shadow("m" if stalker else "s"), "still": 9.0, "left": cr.id % 2 == 0}
		ysort.add_child(e.n)
		_crs[cr.id] = e
	var n: AnimatedSprite2D = e.n
	var p := _lerp_pos(cr).round()
	var dx := Defs.wrap_delta_sub(cr.x, cr.px)
	var moving: bool = dx != 0 or cr.y != cr.py
	e.still = 0.0 if moving else e.still + 1.0
	n.position = p
	e.sh.position = p
	if e.still < 6.0:
		_play(n, "walk")
	elif not stalker:
		_play(n, "graze" if (cr.id + sim.tick / 90) % 3 != 0 else "idle")
	else:
		_play(n, "idle")
	if dx != 0:
		e.left = dx < 0
	_face(n, e.left)
	if cr.hit > 0:
		n.modulate = Color(1.0, 0.45, 0.45) if (cr.hit / 2) % 2 == 0 else Color(2.0, 2.0, 2.0)
	else:
		n.modulate = Color.WHITE

func _update_hero() -> void:
	var n := hero_node
	n.position = hero_pos.round()
	_hero_shadow.position = n.position
	var down: bool = sim.hero_down > 0
	_hero_shadow.visible = not down
	if down:
		_play(n, "idle")
		n.rotation = PI * 0.5
		n.modulate = Color(0.6, 0.6, 0.6)
	else:
		n.rotation = 0.0
		var moving: bool = sim.hero_x != sim.prev_x or sim.hero_y != sim.prev_y
		if sim.hero_swing > 0 or sim.hero_work > 0 and sim.hero_gather >= 0:
			_play(n, "attack")
		else:
			_play(n, "walk" if moving else "idle")
		n.modulate = Color(0.75, 0.88, 1.0) if sim.hero_cold > 0 else Color.WHITE
	if absf(hero_face.x) > 0.01:
		_hero_left = hero_face.x < 0
	_face(n, _hero_left)

## Embers at campfires, butterflies by day near the hero, leaves from trees in view (refreshed 2x/s).
func _update_ambient(delta: float) -> void:
	if ambient == null:
		return
	var cam_local := Vector2(cam_ux - origin.x, hero_pos.y)
	if _amb_anchor == Vector2.INF or absf(cam_ux - _amb_anchor.x) > 1200.0 or absf(hero_pos.y + origin.y - _amb_anchor.y) > 900.0:
		_amb_anchor = Vector2(cam_ux, hero_pos.y + origin.y)
		ambient.reset()
		ambient.add_butterflies(Vector2(40, -30), 2)
		ambient.add_butterflies(Vector2(-90, 50), 2)
	ambient.position = (_amb_anchor - origin).round()
	ambient.night = sim.is_night() or sim.storm_t > 0
	_amb_t -= delta
	if _amb_t > 0.0:
		return
	_amb_t = 0.5
	ambient.clear_sources()
	var view := Rect2(cam_local - Vector2(700, 400), Vector2(1400, 800))
	for b in sim.colony.buildings:
		if b.done and b.kind == "campfire":
			var f := _building_foot(b)
			if view.has_point(f):
				ambient.add_embers(f + Vector2(0, -14) - ambient.position)
	if objects != null:
		for p in objects.canopies_in(view, 8):
			ambient.add_leaf_source(p - ambient.position, 14.0)

func _lerp_pos(a: Dictionary) -> Vector2:
	var fx: float = a.px + Defs.wrap_delta_sub(a.x, a.px) * alpha
	var fy: float = lerpf(a.py, a.y, alpha)
	return Vector2(near_x(fx / SUB_PER_PX) - origin.x, fy / SUB_PER_PX - origin.y)

# --- Overlay -----------------------------------------------------------------------------------------

func _draw() -> void:
	if sim == null:
		return
	var c = sim.colony
	for b in c.buildings:
		_draw_building_marks(b)
	for a in c.agents:
		if a.inside:
			continue
		var p := _lerp_pos(a).round()
		if a.down:
			_bar(p + Vector2(0, -26), float(a.hp) / Defs.COLONIST_HP, Color(0.95, 0.3, 0.25))
		elif a.hp < Defs.COLONIST_HP:
			_bar(p + Vector2(0, -34), float(a.hp) / Defs.COLONIST_HP, Color(0.4, 0.9, 0.4))
	for cr in sim.creatures.list:
		var full: int = Defs.GRAZER_HP if cr.k == Defs.Creature.GRAZER else Defs.STALKER_HP
		if cr.hp < full:
			_bar(_lerp_pos(cr).round() + Vector2(0, -34), float(cr.hp) / full, Color(0.95, 0.35, 0.3))
	_draw_hero_extras()
	if sim.hero_gather >= 0:
		var t := Defs.key_tile(sim.hero_gather)
		var tp := _tile_pos(t.x, t.y)
		var f := float(sim.hero_work) / Defs.HERO_WORK_TICKS
		draw_rect(Rect2(tp + Vector2(2, -8), Vector2(28, 6)), Color(0.11, 0.09, 0.16, 0.8))
		draw_rect(Rect2(tp + Vector2(4, -6), Vector2(24.0 * f, 2)), Color(1.0, 0.85, 0.3))
	if ghost_kind != "":
		var d: Dictionary = Defs.bdef(ghost_kind)
		var gp := _tile_pos(ghost_tile.x, ghost_tile.y)
		var size := Vector2(d.size) * TPX
		if d.has("radius"):
			_draw_radius(ghost_tile, d.size, int(d.radius), Color(1, 1, 1, 0.35))
		var name := Art.building_sprite(ghost_kind)
		if art.has(name):
			var src: Rect2 = Rect2(art.regions[name])
			var foot := gp + Vector2(size.x * 0.5, size.y - 1)
			draw_texture_rect_region(art.atlas, Rect2(foot - Vector2(art.origin(name)), src.size), src, Color(1, 1, 1, 0.6))
		draw_rect(Rect2(gp, size), Color(0.3, 1.0, 0.4, 0.22) if ghost_ok else Color(1.0, 0.25, 0.2, 0.35))
		draw_rect(Rect2(gp, size), Color(0.3, 1.0, 0.4) if ghost_ok else Color(1.0, 0.3, 0.2), false, 2.0)

## Small health bar centred above a point (ink frame, like the HUD).
func _bar(at: Vector2, f: float, col: Color) -> void:
	draw_rect(Rect2(at + Vector2(-12, 0), Vector2(24, 6)), Color(0.11, 0.09, 0.16, 0.85))
	draw_rect(Rect2(at + Vector2(-10, 2), Vector2(20.0 * clampf(f, 0.0, 1.0), 2)), col)

## The hero's swing arc and health bar.
func _draw_hero_extras() -> void:
	if sim.hero_down > 0:
		return
	if sim.hero_swing > 0:
		var f := 1.0 - float(sim.hero_swing) / 6.0
		var ang := hero_face.angle()
		draw_arc(hero_pos.round() + Vector2(0, -14), 24.0, ang - 1.1 + f * 0.6, ang + 0.5 + f * 0.6, 10, Color(1, 1, 0.85, 0.9 - f * 0.6), 3.0)
	if sim.hero_hp < Defs.HERO_HP:
		_bar(hero_pos.round() + Vector2(0, -40), float(sim.hero_hp) / Defs.HERO_HP, Color(0.4, 0.9, 0.4))

func _draw_building_marks(b: Dictionary) -> void:
	var p := _tile_pos(b.x, b.y)
	var size := Vector2(b.w, b.h) * TPX
	var d: Dictionary = Defs.bdef(b.kind)
	if not b.done:
		var cost: Array = d.cost
		var need := 0
		var got := 0
		for r in cost.size():
			need += int(cost[r])
			got += int(b.delivered[r])
		var supply := 1.0 if need == 0 else float(got) / need
		var built := float(b.progress) / (int(d.build) * 100)
		var y := size.y + 2
		draw_rect(Rect2(p + Vector2(2, y), Vector2(size.x - 4, 10)), Color(0.11, 0.09, 0.16, 0.85))
		draw_rect(Rect2(p + Vector2(4, y + 2), Vector2((size.x - 8) * supply, 2)), Color(0.93, 0.66, 0.29))
		draw_rect(Rect2(p + Vector2(4, y + 6), Vector2((size.x - 8) * built, 2)), Color(0.45, 0.85, 0.35))
	else:
		# Output pile (right) and input stock (left): one icon per kind of good held.
		var i := 0
		for r in Defs.RES_COUNT:
			if b.out[r] > 0:
				_icon(r, p + Vector2(size.x - 18 - i * 14, size.y - 16))
				i += 1
		var j := 0
		for r in Defs.RES_COUNT:
			if b.inp[r] > 0:
				_icon(r, p + Vector2(2 + j * 14, size.y - 16))
				j += 1
	if b.id == selected_id:
		draw_rect(Rect2(p - Vector2(2, 2), size + Vector2(4, 4)), Color(1, 0.95, 0.4), false, 2.0)
		if d.has("radius"):
			_draw_radius(Vector2i(b.x, b.y), d.size, int(d.radius), Color(1, 0.95, 0.4, 0.5))

var _icon_src: Array = []        # resource index -> atlas Rect2 of its icon (or an empty Rect2)

func _icon(r: int, at: Vector2) -> void:
	if _icon_src.is_empty():
		for i in Defs.RES_COUNT:
			var name: String = "icon/" + Defs.RES_NAMES[i]
			_icon_src.append(Rect2(art.regions[name]) if art.regions.has(name) else Rect2())
	var src: Rect2 = _icon_src[r]
	if src.size.x > 0.0:
		draw_texture_rect_region(art.atlas, Rect2(at, Vector2(16, 16)), src)

## Outline of a building's work area (radius in tiles around its centre tile).
func _draw_radius(top_left: Vector2i, size: Vector2i, radius: int, col: Color) -> void:
	var cx := top_left.x + size.x / 2
	var cy := top_left.y + size.y / 2
	var p := _tile_pos(cx - radius, cy - radius)
	draw_rect(Rect2(p, Vector2(2 * radius + 1, 2 * radius + 1) * TPX), col, false, 2.0)
