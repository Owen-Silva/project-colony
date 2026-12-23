extends Control
## Minimap: a small top-right map around the hero, drawn the same cheap way as the map view
## (region textures through map.gdshader, one textured rect per visible region, plus one
## _draw for campfire light, building marks, colonist / creature dots and the hero).
##
## Self-contained; the caller only does:
##   const Minimap = preload("res://game/minimap.gd")
##   minimap = Minimap.new()
##   some_canvas_layer.add_child(minimap)       # anchors itself top-right (MARGIN, TOP_OFFSET)
##   minimap.setup(sim, map_view)               # again after a new game / load (or it follows map_view.sim)
## With a map view it shares the map's region cache (one cache per sim: World.map_dirty is drained
## by whoever updates it). It refreshes that cache itself while the map view is closed, within
## BUILD_BUDGET_USEC per frame. map_view may be null: it then keeps its own cache.
## Visual only: never writes sim state; mouse input passes through (MOUSE_FILTER_IGNORE).
## Fog: the same passes as the map (mixed-chunk parchment underlay, terrain, fog over it; see map_view.gd).
## Waypoints: small pins (MapView.draw_waypoints); off-minimap ones sit on its edge with an arrow outward.
## Redraws only when _signature() changes (the view moved a whole minimap px, fog / waypoints / buildings /
## dots changed): the canvas items' draw signals are what a cache of the minimap listens to.
## Size follows the HUD scale (GameTheme.scale_for): SIZE / MARGIN / TOP_OFFSET / ppt are the 720p values,
## x1.5 at 1080p, so the minimap grows with the HUD and stays clear of the top-right speed/zoom badge
## (at 1080p the badge is ~45 px tall: a fixed 36 px top had it drawn over the minimap's top edge).

const CivMarks = preload("res://game/civ_marks.gd")
const Defs = preload("res://sim/defs.gd")
const MapView = preload("res://game/map_view.gd")
const MeView = preload("res://game/me_view.gd")
const CourierLayer = preload("res://game/courier_layer.gd")   # letters: CourierLayer.letters_of(sim)

const SIZE := Vector2(208, 156)     # px
const MARGIN := 8.0                 # from the right edge
const TOP_OFFSET := 36.0            # under the resource bar
const BUILD_BUDGET_USEC := 1000     # while the map view is closed (gameplay frames)
const GameTheme = preload("res://ui/game_theme.gd")

var sim
## MP-VIEW: my pid (main._push_me sets it): the minimap follows MY hero and shows my fog; with its own region
## cache it passes `me` on (a shared cache gets it from the map view).
var me := 0:
	set(v):
		me = v
		if _own_regions != null:
			_own_regions.me = v
var ppt := 2.0                      # screen px per tile (104 x 78 tiles at SIZE)
var mcx := 0.0                      # view centre in tiles (follows the hero)
var mcy := 0.0
var regions                         # MapView.Regions (shared or own)

var _map_view
var _own_regions
var _terrain: Control
var _overlay: Control
var _fogbg: Control
var _fog: Control
var _fog_mat: ShaderMaterial
var _fog_last := PackedFloat32Array([NAN, NAN, NAN, NAN])
var _laid_for := Vector2(-1, -1)    # viewport size the layout was made for
var scale_f := 1.0                  # 1 up to 768p, 1.5 at 1080p, 2 at 1440p (HUD scale / 2)
var _sig := 0                       # signature of what was last drawn (_signature); redraw only when it changes
var _sig_valid := false
var _dk := [-1, -1, -1, -1, -1, -1]  # what the dots hash was computed for (_dots_hash); same key = same dots
var _dots_sim = null
var _dots_h := 0

func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	clip_contents = true
	_layout()
	var bg := ColorRect.new()
	bg.color = MapView.VOID
	bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(bg)
	bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_fog_mat = MapView.make_fog_material()
	_fogbg = Control.new()
	_fogbg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_fogbg.material = _fog_mat
	_fogbg.draw.connect(_draw_fogbg)
	add_child(_fogbg)
	_fogbg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_terrain = Control.new()
	_terrain.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var mat := ShaderMaterial.new()
	mat.shader = load("res://game/map.gdshader")
	mat.set_shader_parameter("palette", MapView.palette_texture())
	_terrain.material = mat
	_terrain.draw.connect(_draw_terrain)
	add_child(_terrain)
	_terrain.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_fog = Control.new()
	_fog.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_fog.material = _fog_mat
	_fog.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
	_fog.draw.connect(_draw_fog)
	add_child(_fog)
	_fog.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_overlay = Control.new()
	_overlay.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_overlay.draw.connect(_draw_overlay)
	add_child(_overlay)
	_overlay.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

## Top right, sized for the HUD scale (re-run when the window size changes).
func _layout() -> void:
	var vs := get_viewport_rect().size
	_laid_for = vs
	scale_f = maxf(1.0, GameTheme.scale_for(vs) / 2.0)
	ppt = 2.0 * scale_f
	set_anchors_and_offsets_preset(Control.PRESET_TOP_RIGHT)
	offset_left = -(SIZE.x + MARGIN) * scale_f
	offset_right = -MARGIN * scale_f
	offset_top = TOP_OFFSET * scale_f
	offset_bottom = (TOP_OFFSET + SIZE.y) * scale_f

## sim: the game's Sim. map_view: the MapView (shares its region cache), or null (own cache).
func setup(p_sim, map_view = null) -> void:
	sim = p_sim
	_map_view = map_view
	if map_view != null:
		regions = map_view.regions
		if regions.sim != p_sim:
			map_view.reset(p_sim)
	else:
		if _own_regions == null:
			_own_regions = MapView.Regions.new()
			_own_regions.me = me
		regions = _own_regions
		regions.reset(p_sim)
	if sim != null:
		mcx = _hero_x() / float(Defs.SUB)
		mcy = _hero_y() / float(Defs.SUB)

## My hero (sub-tile units): the compat fields at N = 1, as before; MeView in a shared world.
func _hero_x() -> int:
	if MeView.eye.x >= 0:
		return MeView.eye.x * Defs.SUB + Defs.SUB / 2   # SPACE: my hero is on another planet: where I look
	return MeView.hero_x(sim, me) if MapView.is_mp(sim) else sim.hero_x

func _hero_y() -> int:
	if MeView.eye.x >= 0:
		return MeView.eye.y * Defs.SUB + Defs.SUB / 2
	return MeView.hero_y(sim, me) if MapView.is_mp(sim) else sim.hero_y

func _process(_delta: float) -> void:
	if _map_view != null and _map_view.sim != sim and _map_view.sim != null:
		setup(_map_view.sim, _map_view)          # main reset the map view for a new game / load
	if sim != null:
		CivMarks.of(sim).update(sim, me)          # lane worldview: copy settlements in sight even while hidden (cheap when idle)
	if sim == null or not is_visible_in_tree():
		return
	if get_viewport_rect().size != _laid_for:
		_layout()
	# Centre snapped to whole minimap px: terrain, fog and marks move together, one px at a time.
	mcx = floorf(_hero_x() / float(Defs.SUB) * ppt) / ppt
	mcy = floorf(_hero_y() / float(Defs.SUB) * ppt) / ppt
	if _map_view == null or not _map_view.visible:
		MapView.refresh_palette()
		regions.update(mcx, mcy, BUILD_BUDGET_USEC)
	MapView.set_fog_view(_fog_mat, _fog_last, size, mcx, mcy, ppt, 1.0)
	var h := _signature()
	if _sig_valid and h == _sig:
		return
	_sig = h
	_sig_valid = true
	_terrain.queue_redraw()
	_fogbg.queue_redraw()
	_fog.queue_redraw()
	_overlay.queue_redraw()

## Cheap int hash of everything the minimap draws (no allocation): the view (centre in minimap px,
## size), explore.version (fog + waypoints), region texture uploads, used-up deposits, and _dots_hash()
## (buildings, the hero's state, the dots). The four canvas items redraw only when it changes, so a cache
## of the minimap (lane perf: a SubViewport re-rendered on their redraws) stays still while nothing moves.
func _signature() -> int:
	var h := floori(mcx * ppt) * 92821 + floori(mcy * ppt)
	h = h * 31 + int(size.x) * 7919 + int(size.y)
	var ex = MapView.sim_explore(sim, me)
	if ex != null:
		h = h * 31 + int(ex.version)
	if regions != null:
		h = h * 31 + int(regions.chunks_built) * 7919 + int(regions.fog_updates)
		h = h * 31 + regions.spent.size()
	var cm = CivMarks.of(sim)                     # lane worldview: remembered civ settlements (drawn by draw_marks)
	if cm != null:
		cm.update(sim, me)
		h = h * 31 + int(cm.version)
	return h * 31 + _dots_hash(ex)

const NONE := []                                  # what a player with no colony has

## Buildings (count, done), the hero's state and every dot on the minimap in minimap px (colonists
## outside; creatures in live vision, the same test as MapView.draw_marks). Sim state only changes in a
## tick or an applied command (sim.view_rev), so with the same tick, commands, view and counts the last
## hash stands (frames between ticks, paused games): no scan. The scan itself is the one it always was
## (a per-dot on-minimap test measured slower than hashing every dot: 55 vs 32 us at pop 60).
func _dots_hash(ex) -> int:
	var mp := MapView.is_mp(sim)
	var c = MeView.colony(sim, me) if mp else sim.colony
	var k0: int = sim.tick
	var k1: int = sim.view_rev
	var k2: int = floori(mcx * ppt) * 92821 + floori(mcy * ppt)
	var k3: int = int(ex.version) if ex != null else 0
	var k4: int = (c.buildings.size() * 92821 + c.agents.size() * 7919 if c != null else 0) + sim.creatures.list.size()
	if mp:                                        # MP-VIEW: every colony and present hero (draw_marks)
		k4 = k4 * 31 + me
		for pid in sim.players.size():
			var p = sim.players[pid]
			var pc = p.colony
			k4 = k4 * 31 + (pc.buildings.size() * 92821 + pc.agents.size() * 7919 if pc != null else 0) + (1 if MeView.present(sim, pid) else 0)
	var k5: int = int(ppt * 64.0) * 92821 + int(size.x) * 7919 + int(size.y)
	if _dots_sim == sim and _dk[0] == k0 and _dk[1] == k1 and _dk[2] == k2 and _dk[3] == k3 and _dk[4] == k4 and _dk[5] == k5:
		return _dots_h
	_dots_sim = sim
	_dk[0] = k0; _dk[1] = k1; _dk[2] = k2; _dk[3] = k3; _dk[4] = k4; _dk[5] = k5
	var h := 0
	var done := 0
	if c != null:
		for b in c.buildings:
			if b.done:
				done += 1
		h = h * 31 + c.buildings.size() * 7919 + done
	h = h * 31 + (1 if (MeView.hero_down(sim, me) if mp else sim.hero_down) > 0 else 0)
	var q := ppt / float(Defs.SUB)
	if c != null:
		for a in c.agents:
			if a.inside:
				continue
			h = h * 31 + floori(a.x * q) * 7919 + floori(a.y * q) * 2 + (1 if a.down else 0)
	if mp:
		h = _dots_hash_others(h, ex, q)
	for cr in sim.creatures.list:
		if ex != null and not ex.is_live(cr.x / Defs.SUB, cr.y / Defs.SUB):
			continue
		h = h * 31 + floori(cr.x * q) * 7919 + floori(cr.y * q)
	if mp and CourierLayer.letters_of(sim) != null:       # letters (v0.2.0): only once the first letter exists
		h = _dots_hash_letters(h, ex)
	_dots_h = h
	return h

## Letters: every courier I may see (MapView.courier_icons: the same fog rule draw_letters uses) at its position
## in minimap px, and the sender-colony marks count, so the minimap redraws as couriers walk and when a mark
## appears. The scan runs only when the dots key changed (a new tick), like the rest of _dots_hash.
var _ci: Array = []                               # courier_icons scratch (reused)
func _dots_hash_letters(h: int, ex) -> int:
	var n := MapView.courier_icons(sim, me, ex, _ci)
	h = h * 31 + n
	for i in n:
		var tp: Vector2 = _ci[i][0]
		h = h * 31 + floori(tp.x * ppt) * 7919 + floori(tp.y * ppt) * 2
	return h * 31 + int(CourierLayer.letters_of(sim).marks_list.size())

## MP-VIEW: the other colonies' buildings I see (on my explored tiles: count, done), their people in my live vision
## and every other present hero in my live vision (minimap px, down): the same things MapView.draw_marks draws for
## them under the PvP fog, so a rival thing coming into / out of sight changes the hash (and the cached minimap).
func _dots_hash_others(h: int, ex, q: float) -> int:
	for pid in sim.players.size():
		if pid == me:
			continue
		var oc = sim.players[pid].colony
		var seen := 0
		var done := 0
		for b in (oc.buildings if oc != null else NONE):
			if not MapView.sees_built_b(ex, b):
				continue
			seen += 1
			if b.done:
				done += 1
		h = h * 31 + seen * 7919 + done
		for a in (oc.agents if oc != null else NONE):
			if a.inside or not MeView.sees_live(ex, a.x / Defs.SUB, a.y / Defs.SUB):
				continue
			h = h * 31 + floori(a.x * q) * 7919 + floori(a.y * q) * 2 + (1 if a.down else 0)
		if MeView.present(sim, pid):
			var hx := MeView.hero_x(sim, pid)
			var hy := MeView.hero_y(sim, pid)
			if MeView.sees_live(ex, hx / Defs.SUB, hy / Defs.SUB):
				h = h * 31 + floori(hx * q) * 7919 + floori(hy * q) * 2 + (1 if MeView.hero_down(sim, pid) > 0 else 0)
	return h

## Screen point (local to the minimap) of a tile position, at the wrapped copy nearest the centre.
func tile_pos_to_screen(tx: float, ty: float) -> Vector2:
	var w := float(Defs.WORLD_W)
	var d := fposmod(tx - mcx + w * 0.5, w) - w * 0.5
	var c := size * 0.5
	return Vector2(c.x + d * ppt, c.y + (ty - mcy) * ppt)

func _draw_terrain() -> void:
	if regions != null:
		regions.draw(_terrain, size, mcx, mcy, ppt)

func _draw_fogbg() -> void:
	if regions != null:
		regions.draw_fog(_fogbg, size, mcx, mcy, ppt, true)

## The fog layer over the terrain: the region cache draws every region in view (unbuilt ones
## as deep fog); before setup there is no cache, so plain parchment.
func _draw_fog() -> void:
	if regions != null:
		regions.draw_fog(_fog, size, mcx, mcy, ppt)
	else:
		MapView.draw_fog_backdrop(_fog, size, mcy, ppt)

func _draw_overlay() -> void:
	if sim == null:
		return
	# Waypoints: smaller pins, the ones off the minimap pinned to its edge with an arrow (no names).
	var px := maxi(1, GameTheme.scale_for(get_viewport_rect().size) - 1)
	MapView.draw_marks(_overlay, self, sim, 0, false, px, Rect2(Vector2.ZERO, size))
	# Frame last (over the edge pins). Inset so clip_contents keeps all of the 2 px line.
	_overlay.draw_rect(Rect2(Vector2.ONE, size - Vector2(2, 2)), Color(0, 0, 0, 0.85), false, 2.0)
	_overlay.draw_rect(Rect2(Vector2(2.5, 2.5), size - Vector2(5, 5)), Color(1, 1, 1, 0.18), false, 1.0)
