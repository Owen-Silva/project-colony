extends Node2D
## Stage 3 in the world view (lane s3b-view). Created by game/colony_view.gd (`attach`), driven from its
## `update_sprites` (`update`), cleared by its `reset`. Visual only: reads the sim, never writes it, except
## draining the view-only `sim.fx` list (NOTES "Stage 3 contract", Hazards).
## - Per finished building, pooled nodes under ONE container that is a child of the building's colony_view
##   sprite (they move and y-sort with it and are freed with it): wind turbine rotor (fx/turbine_rotor at
##   Industry.TURBINE_HUB, speed x wind % / 100, stopped while burning), mine ore pile (fx/ore_pile/<res> at
##   MINE_PILE by b.ore), fire (fx/fire + fx/fire_smoke, more flames for bigger footprints, growing over the
##   first seconds; the building darkens as it burns), coal generator stack smoke (fuelled + running),
##   smelter sparks + stack smoke (a colonist smelting right now), wear badge (b.wear >= WEAR_SHOWN). Sites get nothing;
##   stage 1-2 buildings only get fire / wear. State is re-read only when sim.tick changes; containers off
##   screen are hidden.
## - Power wires (IndustryDraw) for a spanning forest of colony.power.links (`spanning_links`: every pole and
##   building joined exactly as the sim's networks, without the web of every pair in range): retained per-region CanvasItems (WireBucket, 1024 px
##   cells) redrawn only when the links change (checked once per sim second) or the zoom changes. Drawn above
##   the y-sorted world (this node shows behind colony_view's own overlay), positioned relative to the colony
##   home so a network across the E-W seam stays in one piece.
## - sim.fx: lightning = a bolt onto the building + a screen flash (`flash`, read by night_overlay); fire_out
##   = steam puff; fire_burnout / fire_destroyed = dark smoke; repaired = sparks.
## - Night: `glow_names` / `glow_hosts` / `glow_n` (working smelters, fuelled generators) and `lit(id)` for
##   game/night_overlay.gd (glow sprites over the grade, their LIT lights only while working).

const MeView = preload("res://game/me_view.gd")
const Defs = preload("res://sim/defs.gd")
const Levels = preload("res://sim/levels.gd")
const Industry = preload("res://game/art/recipes/industry.gd")
const IndustryDraw = preload("res://game/art/industry_draw.gd")
const P = preload("res://game/art/palette.gd")
const TPX := Defs.TILE_PX
const WPX := float(Defs.WORLD_W * Defs.TILE_PX)
const WEAR_SHOWN := 40              # badge from this wear (a hauler brings a part at the same 40)
const CELL := 1024.0                # wire region size (px): one CanvasItem per cell, culled by the renderer
const CULL_MARGIN := 160.0          # px around the view where FX stay shown
const GEN_STACK := Vector2(16, -92) # coal_generator stack-top centre from its origin (industry.gd stack cap)
const GEN_CLEAN := 7                # from this level the generator is a fusion ring: no stack, no smoke
const SMELTER_STACK := Vector2(0, -93)
## The furnace top of the smelter art at each higher level (works_art.gd / levels_art.gd works_sig), from the origin.
const SMELTER_STACKS := {2: Vector2(36, -74), 3: Vector2(38, -90), 4: Vector2(-26, -112), 5: Vector2(38, -106),
	6: Vector2(33, -93), 7: Vector2(-30, -120)}
const CHAR := Color(0.62, 0.52, 0.48)   # a burning building darkens toward this
## Flame / smoke spots (art px from the building origin) by footprint size 1..3; x / y scale with w / h.
const FIRE_SPOTS := [
	[],
	[[Vector2(0, -20)], [Vector2(1, -40)]],
	[[Vector2(-11, -38), Vector2(12, -46), Vector2(1, -24)], [Vector2(-6, -62), Vector2(11, -70)]],
	[[Vector2(-24, -58), Vector2(2, -68), Vector2(26, -56), Vector2(-12, -34), Vector2(16, -38)],
		[Vector2(-14, -86), Vector2(14, -94), Vector2(0, -74)]],
]
const PUFF_MAX := 24
const BOLT_TIME := 0.32

var cv                              # game/colony_view.gd (positions, building sprites, sim)
var art
var flash := 0.0                    # lightning screen flash 0..1 (night_overlay draws it, decays here)
var glow_n := 0                     # glows this tick: glow_names[i] on glow_hosts[i] (a building Sprite2D)
var glow_names: PackedStringArray = []
var glow_hosts: Array = []
var wire_rebuilds := 0              # bucket redraws queued (tests: nothing changes -> no redraws)
var wire_count := 0                 # wires drawn now
var cull := true

var _fx := {}                       # building id -> entry (see _entry)
var _frames := {}                   # fx anim name -> SpriteFrames (shared by every node using it)
var _gen := 0                       # refresh generation (entry seen stamps)
var _tick := -1
var _force := true
var _working := {}                  # building id -> _gen when a colonist was crafting there
var _wires: Node2D                  # buckets parent, placed at the anchor each frame
var _buckets := {}                  # Vector2i cell -> WireBucket
var _anchor_wx := 0.0               # world px x the wire coordinates are relative to (colony home)
var _wire_sec := -1
var _wire_sig := 0
var _wire_zoom := -1.0
var _puffs: Array = []              # pooled one-shot AnimatedSprite2D (meta "t" = seconds left)
var _bolt: Bolt
var _view := Rect2()

## One retained CanvasItem of wires (pairs of points in the layer's space).
class WireBucket extends Node2D:
	var segs := PackedVector2Array()
	var z := 2.0
	func _draw() -> void:
		var thin := 1.0 / z if z < 1.0 else 0.0
		for i in range(0, segs.size() - 1, 2):
			var a := segs[i]
			var b := segs[i + 1]
			if thin <= 0.0:
				IndustryDraw.draw_wire(self, a, b, 1.0)
			else:      # strategy zoom: one ink line, 1 screen px (draw_wire's own < 1x rule, in world space)
				var n := clampi(int(a.distance_to(b) / 16.0), 4, 12)
				draw_polyline(IndustryDraw.wire_points(a, b, -1.0, n), P.INK, maxf(2.0, thin), false)

## A short lightning bolt from the sky onto a roof (drawn once per strike, faded by modulate).
class Bolt extends Node2D:
	var pts := PackedVector2Array()
	var fork := PackedVector2Array()
	var t := 0.0
	func _draw() -> void:
		for p: PackedVector2Array in [fork, pts]:
			if p.size() < 2:
				continue
			var w := 1.0 if p == fork else 1.6
			draw_polyline(p, Color(0.55, 0.7, 1.0, 0.28), 12.0 * w, false)
			draw_polyline(p, Color(0.85, 0.92, 1.0, 0.85), 4.0 * w, false)
			draw_polyline(p, Color(1, 1, 1), 2.0 * w, false)

func setup(p_cv) -> void:
	cv = p_cv
	art = cv.art
	show_behind_parent = true      # above the y-sorted world, under colony_view's bars / ghost / selection
	_wires = Node2D.new()
	add_child(_wires)
	_bolt = Bolt.new()
	_bolt.visible = false
	add_child(_bolt)

## New game / load (sim ids start over): drop every entry (their nodes go with the building sprites).
func reset() -> void:
	for id in _fx.keys():
		_drop(id)
	for k in _buckets:
		(_buckets[k] as Node).queue_free()
	_buckets.clear()
	for n in _puffs:
		(n as Node).visible = false
	_bolt.visible = false
	flash = 0.0
	glow_n = 0
	wire_count = 0
	_working.clear()
	_tick = -1
	_wire_sec = -1
	_wire_sig = 0
	_force = true

## True while a smelter is working / a coal generator is fuelled (its night light and glow are on).
func lit(id: int) -> bool:
	var e = _fx.get(id)
	return e != null and e.lit

## Every frame (colony_view.update_sprites, after the building sprites).
func update(delta: float) -> void:
	var sim = cv.sim
	if sim == null:
		return
	var c = sim.colony
	var mp: bool = MeView.is_mp(sim)   # MP-VIEW: every colony's FX and wires (N=1: exactly the one-colony path)
	if not sim.fx.is_empty():
		_drain(sim)
	_place_wires()
	if _bolt.visible or flash > 0.0:
		_tick_bolt(delta)
	if not _puffs.is_empty():
		_tick_puffs(delta)
	var z: float = cv.zoom
	if sim.tick != _tick or _force:
		_tick = sim.tick
		if mp:
			_refresh_all(sim)
		elif c != null:
			_refresh(c)
		if sim.tick / 30 != _wire_sec or _force:
			_wire_sec = sim.tick / 30
			var sig: int = _wire_sig_all(sim) if mp else (c.power.links.hash() ^ c.buildings.size() if c != null else 0)
			if sig != _wire_sig or _force:
				_wire_sig = sig
				if mp:
					_rebuild_wires_all(sim)
				elif c != null:
					_rebuild_wires(c)
		_force = false
	if z != _wire_zoom:
		_wire_zoom = z
		for k in _buckets:
			var wb: WireBucket = _buckets[k]
			wb.z = z
			if not wb.segs.is_empty():
				wb.queue_redraw()
				wire_rebuilds += 1

# --- Per-building FX ----------------------------------------------------------------------------------

func _refresh(c) -> void:
	_refresh_begin()
	_refresh_sweep(_refresh_colony(c))

## MP-VIEW: one pass over every player's colony (building ids are world-unique, so _fx / _working stay keyed by id).
func _refresh_all(sim) -> void:
	_refresh_begin()
	var seen := 0
	for pl in sim.players:
		if pl.colony != null:
			seen += _refresh_colony(pl.colony)
	_refresh_sweep(seen)

func _refresh_begin() -> void:
	_gen += 1
	glow_n = 0
	_view = _view_rect()

## One colony's FX pass; returns how many FX entries it saw.
func _refresh_colony(c) -> int:
	for a in c.agents:
		var t = a.task
		if t is Dictionary and t.get("k", "") == "craft" and t.get("w", false):
			_working[int(t.b)] = _gen
	var wind: int = c.power.wind_pct(c)
	var seen := 0
	for b in c.buildings:
		var e = _fx.get(b.id)
		if not b.done:
			continue                        # sites: no FX (a site never has an entry; see the sweep)
		var fire := int(b.get("fire", 0))
		var wear := int(b.get("wear", 0))
		if e == null and fire <= 0 and wear < WEAR_SHOWN and not Defs.is_s3_kind(b.kind):
			continue
		var be = cv._bld.get(b.id)
		var host: Sprite2D = be.s if be != null else null
		if host == null:
			continue
		if e == null or e.host != host:
			if e != null:
				_drop(b.id)
			e = _entry(b, host)
		e.seen = _gen
		seen += 1
		if cull:
			var vis := _view.has_point(host.global_position)
			if e.root.visible != vis:
				e.root.visible = vis
		_apply(e, b, fire, wear, wind)
	return seen

func _refresh_sweep(seen: int) -> void:
	if seen != _fx.size():
		for id in _fx.keys():
			if _fx[id].seen != _gen:
				_drop(id)
				_working.erase(id)

func _entry(b: Dictionary, host: Sprite2D) -> Dictionary:
	var root := Node2D.new()
	host.add_child(root)
	var e := {"host": host, "root": root, "seen": _gen, "lit": false, "rotor": null, "pile": null, "pile_res": -1,
			"flames": [], "smokes": [], "fire_on": 0, "stack": null, "smoke": null, "wear": null, "charred": false}
	_fx[b.id] = e
	return e

func _drop(id: int) -> void:
	var e: Dictionary = _fx[id]
	if is_instance_valid(e.root):
		e.root.queue_free()
	if is_instance_valid(e.host) and e.charred:
		e.host.self_modulate = Color.WHITE
	_fx.erase(id)

func _apply(e: Dictionary, b: Dictionary, fire: int, wear: int, wind: int) -> void:
	var burning := fire > 0
	var lit := false
	var glow := ""
	match b.kind:
		"wind_turbine":
			var r: AnimatedSprite2D = e.rotor
			if r == null:
				r = _anim("fx/turbine_rotor", Vector2(Industry.TURBINE_HUB))
				r.frame = b.id % 6
				e.root.add_child(r)
				e.rotor = r
			r.speed_scale = 0.0 if burning else wind / 100.0
		"mine":
			var res := int(b.get("ore", -1))
			if res != e.pile_res:
				e.pile_res = res
				var name := "fx/ore_pile/" + ("coal" if res == Defs.Res.COAL else "iron")
				if res >= 0 and art.has(name):
					if e.pile == null:
						e.pile = Sprite2D.new()
						e.pile.centered = false
						e.pile.position = Vector2(Industry.MINE_PILE)
						e.root.add_child(e.pile)
					e.pile.texture = art.tex(name)
					e.pile.offset = -Vector2(art.origin(name))
				if e.pile != null:
					e.pile.visible = res >= 0
		"coal_generator":
			lit = not burning and int(b.get("fuel", 0)) > 0
			var gl := Levels.lv(b)
			glow = "building/coal_generator.glow" if gl <= 1 else ""     # the glow is the L1 plant's own shape
			_stack(e, "stack", "fx/gen_smoke", GEN_STACK, gl < GEN_CLEAN and lit and int(b.get("pw", 0)) > 0)
		"smelter":
			lit = not burning and _working.get(b.id, -1) == _gen
			var sl := Levels.lv(b)
			var top: Vector2 = SMELTER_STACKS.get(sl, SMELTER_STACK)
			glow = "building/smelter.glow" if sl <= 1 else ""     # the glow is the L1 furnace's own shape
			_stack(e, "stack", "fx/smelter_sparks", top, lit)
			_stack(e, "smoke", "fx/gen_smoke", top + Vector2(0, 1), lit)   # under the sparks: reads from afar
	e.lit = lit
	if lit and art.has(glow):
		_glow(glow, e.host)
	_fire(e, b, fire)
	var worn := wear >= WEAR_SHOWN
	if worn and e.wear == null and art.has("fx/wear"):
		var s := Sprite2D.new()
		s.texture = art.tex("fx/wear")
		s.centered = false
		s.offset = -Vector2(art.origin("fx/wear"))
		s.position = Vector2(b.w * TPX * 0.5 - 7, -b.h * TPX - 6)
		e.root.add_child(s)
		e.wear = s
	if e.wear != null:
		e.wear.visible = worn

## A chimney effect (generator smoke, smelter sparks + smoke) in entry slot `key`, made on first use; "smoke"
## goes under everything else on the building.
func _stack(e: Dictionary, key: String, name: String, at: Vector2, on: bool) -> void:
	var n: AnimatedSprite2D = e[key]
	if n == null:
		if not on:
			return
		n = _anim(name, at)
		e.root.add_child(n)
		if key == "smoke":
			e.root.move_child(n, 0)
		e[key] = n
	n.position = at                 # an upgrade moves the stack
	n.visible = on

func _fire(e: Dictionary, b: Dictionary, fire: int) -> void:
	var want := 0
	if fire > 0:
		var sz := clampi(maxi(b.w, b.h), 1, 3)
		var spots: Array = FIRE_SPOTS[sz]
		if e.flames.is_empty():
			var k := Vector2(float(b.w) / sz, float(b.h) / sz)
			for i in spots[1].size():                       # smoke first: drawn under the flames
				var s := _anim("fx/fire_smoke", (spots[1][i] as Vector2) * k)
				s.frame = (i * 3 + b.id) % 8
				s.speed_scale = 0.85 + 0.1 * (i % 3)
				e.root.add_child(s)
				e.smokes.append(s)
			for i in spots[0].size():
				var f := _anim("fx/fire", (spots[0][i] as Vector2) * k)
				f.frame = (i * 5 + b.id) % 8
				f.speed_scale = 0.9 + 0.12 * (i % 3)
				f.flip_h = i % 2 == 1
				e.root.add_child(f)
				e.flames.append(f)
		want = mini(e.flames.size(), 1 + fire / 4)             # a fire takes hold over its first seconds
	if fire > 0:                                              # darkens over the first 40 s (once a sim second)
		var m := Color.WHITE.lerp(CHAR, clampf(fire / 40.0, 0.25, 1.0))
		if e.host.self_modulate != m:
			e.host.self_modulate = m
		e.charred = true
	elif e.charred:
		e.host.self_modulate = Color.WHITE
		e.charred = false
	if want == e.fire_on:
		return
	e.fire_on = want
	for i in e.flames.size():
		e.flames[i].visible = i < want
	var smokes := (want + 1) / 2
	for i in e.smokes.size():
		e.smokes[i].visible = i < smokes

func _glow(name: String, host: Node2D) -> void:
	if glow_n == glow_hosts.size():
		glow_hosts.append(host)
		glow_names.append(name)
	else:
		glow_hosts[glow_n] = host
		glow_names[glow_n] = name
	glow_n += 1

func _anim(name: String, at: Vector2) -> AnimatedSprite2D:
	var n := AnimatedSprite2D.new()
	if art.has(name):
		if not _frames.has(name):
			_frames[name] = art.sprite_frames({"a": name})
		n.sprite_frames = _frames[name]
		n.offset = -Vector2(art.origin(name))
		n.play("a")
	n.centered = false
	n.position = at
	return n

## The view in canvas px (+ margin), for hiding off-screen FX.
func _view_rect() -> Rect2:
	if not is_inside_tree():
		return Rect2(-1e9, -1e9, 2e9, 2e9)
	var vp := get_viewport()
	var inv := vp.get_canvas_transform().affine_inverse()
	var r := inv * vp.get_visible_rect()
	return r.grow(CULL_MARGIN + 140.0)        # + the tallest sprite's rise above its foot

# --- Wires ---------------------------------------------------------------------------------------------

## Keep the wire layer at the anchor's on-screen copy (floating origin + E-W wrap); no redraw.
func _place_wires() -> void:
	var p := Vector2(cv.near_x(_anchor_wx) - cv.origin.x, -cv.origin.y)
	if _wires.position != p:
		_wires.position = p

## Rebuild the per-cell wire lists from power.links; only buckets whose list changed redraw.
func _rebuild_wires(c) -> void:
	_anchor_wx = float(c.home.x * TPX)
	var lists := {}
	wire_count = 0
	_wire_lists(c, lists)
	_apply_wire_lists(lists)

## MP-VIEW: every colony's wires, wrapped relative to MY colony's home (cv.me; main sets it).
func _rebuild_wires_all(sim) -> void:
	var mine = MeView.colony(sim, cv.me)
	if mine == null:                 # I have no colony: any colony's home will do as the anchor
		for pl in sim.players:
			if pl.colony != null:
				mine = pl.colony
				break
	if mine == null:
		_apply_wire_lists({})
		return
	_anchor_wx = float(mine.home.x * TPX)
	var lists := {}
	wire_count = 0
	var me_i: int = cv.me if cv.me >= 0 and cv.me < sim.players.size() else 0
	for pid in sim.players.size():
		var pc = sim.players[pid].colony
		if pc != null:
			_wire_lists(pc, lists, pid != me_i)
	_apply_wire_lists(lists)

func _wire_sig_all(sim) -> int:
	var sig := 0
	for pl in sim.players:
		if pl.colony != null:
			sig = sig * 31 + (pl.colony.power.links.hash() ^ pl.colony.buildings.size())
	return sig * 31 + cv.fog_gen   # PvP fog: a rival building out of fog (or a new me) re-lists the wires

## One colony's spanning wires into `lists` (cell -> PackedVector2Array of segment ends). `fog` (MP, a rival's
## colony): a wire only between two buildings colony_view draws (both on land I have explored).
func _wire_lists(c, lists: Dictionary, fog := false) -> void:
	var by_id := {}
	for b in c.buildings:
		by_id[b.id] = b
	for l in spanning_links(c.power.links, by_id):
		if fog and not (cv._bld.has(l[0]) and cv._bld.has(l[1])):
			continue
		var a = by_id[l[0]]
		var b = by_id[l[1]]
		var fa := _foot(a)
		var fb := _foot(b)
		var pa := fa + _wire_off(a, fb.x - fa.x)
		var pb := fb + _wire_off(b, fa.x - fb.x)
		var mid := (pa + pb) * 0.5
		var cell := Vector2i(floori(mid.x / CELL), floori(mid.y / CELL))
		if not lists.has(cell):
			lists[cell] = PackedVector2Array()
		var arr: PackedVector2Array = lists[cell]
		arr.append(pa)
		arr.append(pb)
		lists[cell] = arr
		wire_count += 1

func _apply_wire_lists(lists: Dictionary) -> void:
	for cell in lists:
		var wb: WireBucket = _buckets.get(cell)
		if wb == null:
			wb = WireBucket.new()
			wb.z = cv.zoom
			_wires.add_child(wb)
			_buckets[cell] = wb
		if wb.segs != lists[cell]:
			wb.segs = lists[cell]
			wb.visible = true
			wb.queue_redraw()
			wire_rebuilds += 1
	for cell in _buckets:
		var wb: WireBucket = _buckets[cell]
		if not lists.has(cell) and not wb.segs.is_empty():
			wb.segs = PackedVector2Array()
			wb.visible = false
			wb.queue_redraw()
			wire_rebuilds += 1

## The wires worth drawing: power.links holds EVERY pair in range (each pole to every pole within 8 tiles and
## every building within 5), a web when drawn. This is a spanning forest of it (Kruskal, shortest first; pole
## to pole spans count half so the poles chain first, then each building hangs on its nearest pole, and a
## building carries two wires only when it is what joins two pole groups). Same networks as the sim:
## (nodes - networks) wires. Deterministic (ties by ids).
func spanning_links(links: Array, by_id: Dictionary) -> Array:
	var edges: Array = []
	for l in links:
		var a = by_id.get(l[0])
		var b = by_id.get(l[1])
		if a == null or b == null:
			continue
		var w := _foot(a).distance_to(_foot(b))
		if a.kind == "power_pole" and b.kind == "power_pole":
			w *= 0.5
		edges.append([w, int(l[0]), int(l[1])])
	edges.sort_custom(func(p, q): return p[0] < q[0] or (p[0] == q[0] and (p[1] < q[1] or (p[1] == q[1] and p[2] < q[2]))))
	var parent := {}
	var out: Array = []
	for e in edges:
		var ra := _root(parent, e[1])
		var rb := _root(parent, e[2])
		if ra != rb:
			parent[maxi(ra, rb)] = mini(ra, rb)
			out.append([e[1], e[2]])
	return out

static func _root(parent: Dictionary, i: int) -> int:
	while parent.has(i) and parent[i] != i:
		var up: int = parent[i]
		parent[i] = parent.get(up, up)
		i = up
	return i

## A building's foot (bottom centre of its footprint) in wire-layer px: x relative to the anchor, wrapped
## the short way round.
func _foot(b: Dictionary) -> Vector2:
	var wx: float = float(b.x * TPX) + b.w * TPX * 0.5
	return Vector2(wrapf(wx - _anchor_wx, -WPX * 0.5, WPX * 0.5), float(b.y * TPX) + b.h * TPX - 1)

## Where a wire meets a building (offset from its foot). A pole hangs it on the insulator facing the other end.
func _wire_off(b: Dictionary, toward_dx: float) -> Vector2:
	if b.kind == "power_pole":
		return Vector2(Industry.POLE_TOPS[0] if toward_dx < -2.0 else Industry.POLE_TOPS[1])
	if Industry.WIRE_ANCHOR.has(b.kind):
		return Vector2(Industry.WIRE_ANCHOR[b.kind])
	return Vector2(0, -b.h * TPX - 8)

# --- sim.fx --------------------------------------------------------------------------------------------

func _drain(sim) -> void:
	var mp: bool = MeView.is_mp(sim)
	var mine = MeView.colony(sim, cv.me) if mp else null
	var ex = MeView.explore(sim, cv.me) if mp else null
	for f in sim.fx:
		var k: String = f.get("k", "")
		var b = _building_any(sim, int(f.get("id", 0))) if mp else (sim.colony.building(int(f.get("id", 0))) if sim.colony != null else null)
		var w: int = b.w if b != null else 1
		var h: int = b.h if b != null else 1
		if mp and (mine == null or mine.building(int(f.get("id", 0))) == null) \
				and not MeView.sees_built(ex, int(f.get("x", 0)) + w / 2, int(f.get("y", 0)) + h / 2):
			continue        # PvP fog: a rival building's bolt / smoke / sparks only on land I have explored
		var foot: Vector2 = cv._tile_pos(int(f.get("x", 0)), int(f.get("y", 0))) + Vector2(w * TPX * 0.5, h * TPX - 1)
		match k:
			"lightning":
				_strike(foot + Vector2(0, -h * TPX - 10))
			"fire_out":
				for i in w:
					_puff("fx/gen_smoke", foot + Vector2((i - (w - 1) * 0.5) * 22, -h * TPX * 0.7), 1.1)
			"fire_burnout", "fire_destroyed":
				for i in w + 1:
					_puff("fx/fire_smoke", foot + Vector2((i - w * 0.5) * 20, -h * TPX * 0.5 - (i % 2) * 8), 1.4)
			"repaired":
				_puff("fx/smelter_sparks", foot + Vector2(w * TPX * 0.5 - 7, -h * TPX - 6), 0.6)
	sim.fx.clear()

## MP-VIEW: a building by id in any colony (ids are world-unique).
func _building_any(sim, id: int):
	for pl in sim.players:
		if pl.colony != null:
			var b = pl.colony.building(id)
			if b != null:
				return b
	return null

func _strike(at: Vector2) -> void:
	var pts := PackedVector2Array()
	var x := 0.0
	var top := -380.0
	var n := 14
	var seed_ := int(at.x * 13.0 + at.y * 7.0) & 0xffff
	for i in n + 1:
		var y := top * (1.0 - float(i) / n) + (float(posmod(seed_ * (i + 11) * 40503, 13)) - 6.0 if i > 0 and i < n else 0.0)
		if i > 0 and i < n:
			x += float(posmod(seed_ * (i + 3) * 2654435761, 41)) - 20.0
		pts.append(Vector2(x, y))
	var drift := pts[n].x                              # spread the drift so the bolt lands on the roof, no last-step slant
	for i in n + 1:
		pts[i] = Vector2(pts[i].x - drift * float(i) / n, pts[i].y)
	var fork := PackedVector2Array()                 # one short side branch from a third of the way down
	var k := n / 3
	var side := 1.0 if posmod(seed_, 2) == 0 else -1.0
	fork.append(pts[k])
	for j in 4:
		fork.append(fork[j] + Vector2(side * (14.0 + float(posmod(seed_ * (j + 5), 9))), 22.0 + float(posmod(seed_ * (j + 7), 11))))
	_bolt.pts = pts
	_bolt.fork = fork
	_bolt.position = at
	_bolt.t = BOLT_TIME
	_bolt.modulate = Color.WHITE
	_bolt.visible = true
	_bolt.queue_redraw()
	flash = 1.0

func _tick_bolt(delta: float) -> void:
	flash = maxf(0.0, flash - delta * 5.0)
	if _bolt.visible:
		_bolt.t -= delta
		if _bolt.t <= 0.0:
			_bolt.visible = false
		else:
			_bolt.modulate.a = clampf(_bolt.t / BOLT_TIME * 1.6, 0.0, 1.0)

func _puff(name: String, at: Vector2, life: float) -> void:
	if not art.has(name):
		return
	var n: AnimatedSprite2D = null
	for p in _puffs:
		if not p.visible:
			n = p
			break
	if n == null:
		if _puffs.size() >= PUFF_MAX:
			return
		n = _anim(name, at)
		add_child(n)
		_puffs.append(n)
	if not _frames.has(name):
		_frames[name] = art.sprite_frames({"a": name})
	n.sprite_frames = _frames[name]
	n.offset = -Vector2(art.origin(name))
	n.position = at
	n.frame = 0
	n.play("a")
	n.modulate = Color.WHITE
	n.set_meta("t", life)
	n.set_meta("life", life)
	n.visible = true

func _tick_puffs(delta: float) -> void:
	for n: AnimatedSprite2D in _puffs:
		if not n.visible:
			continue
		var t: float = n.get_meta("t") - delta
		n.set_meta("t", t)
		if t <= 0.0:
			n.visible = false
			n.stop()
		else:
			n.modulate.a = clampf(t / (n.get_meta("life") * 0.4), 0.0, 1.0)
			n.position.y -= delta * 10.0
