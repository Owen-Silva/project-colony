extends Node2D
## Other civilizations' settlements, drawn where they stand (lane civs, 2026-12-05). View only: reads
## sim.civs (static sites, cached layouts), never writes sim state; people and smoke are cosmetic and
## driven by view time.
##
## Per settlement in range (sim.civs.settlements_in_rect round the view, every REFRESH_S):
##  - its style's art (game/art/civ_art.gd) is built once per style on a worker thread;
##  - the chunks under its site are generated ahead, one per frame, yielding to the chunk streamer, so
##    the first sim.civs.layout(sid) only reads cached terrain;
##  - draws are recorded into pooled CanvasItems within a per-frame budget (budget_usec):
##      ground   one item in THIS node (main adds it right after `objects`: above terrain + decor,
##               under shadows and the y-sorted world): fields, roads, the plaza;
##      rows     one y-sorted holder in `ysort` with one item per tile row (at the row's foot line, like
##               game/object_layer.gd): buildings, walls, props, so the hero walks behind a roof and in
##               front of a wall; plus one smoke item (z_index 1: above the roofs) redrawn at SMOKE_HZ;
##      glow     one holder in this layer's own CanvasLayer (GLOW_LAYER, above the night grade at layer 1,
##               under the map/HUD layers 3+): lit window glass redrawn at its daylight colour (like the
##               grade does for the colony's windows) plus additive light pools that brighten what the
##               grade darkened (doors, fires; aliens in their style colour). Shown only after dusk.
##  - cosmetic walkers (pooled, CD.PEOPLE_MAX_VIEW, nearest settlements first) walk between doors,
##    fields and the plaza along the roads (BFS over road tiles from the plaza); hidden below 0.5x.
## Every LAYOUT_S the layout is re-asked (cached in sim.civs); a new layout.key rebuilds in the background
## and swaps in (growth, a shrink, a fall). Settlements leaving range (LEAVE_MARGIN) are released to the pools.
## Lane civs2 (shrink + fall): buildings[layout.occupied..] are ABANDONED (their "<role>/<tech>/a" sprite:
## same size and place, derelict; no glass glow, no smoke, no walker uses their doors); a fallen civ
## (layout.ruins) draws every building as its ruin ("<role>/<tech>/r"), its wall ring broken in runs
## ("wall/<k>/hr|vr|postr|rubble"), fire pits / crates / hay / banners as "prop/rubble", its streets
## overgrown in patches; no fields, smoke, glow or walkers.
## Lane ruins: those derelict sprites are a separate, small atlas per (style, tech) (civ_art.build_derelict),
## built on the same worker path only when a settlement first needs one: a fallen civ's settlement within
## ART_MARGIN asks for it ahead; a layout that shrank or fell holds its build job (the old draws stay up)
## until the set is ready, so it swaps in whole, never popping. Batches draw from two textures (items with a
## 4th element come from the derelict atlas). Variants come from the settlement / building / tile id: each
## ruin's collapse shape, burned ruins round 0-2 hashed fire spots, worn / overgrown / gone street tiles with
## weeds and debris on them (all streets of a ruin; a shrunk town's streets near its empty houses only,
## three tiles in five). At most DART_KEEP sets stay cached (least recently used, unused ones dropped).
## Hover: the mouse over a site in range (circle x, y, r in tiles, as sim.civs.owner_at) shows ONE line,
## settlement(sid).line, in a GameTooltip note above-right of the cursor, drawn in this layer's own
## screen-space CanvasLayer (HOVER_LAYER: above the night grade, under the map/HUD; the HUD's own tip,
## below-right of the cursor, stays clear of it). The site hit-test runs when the mouse changes tile; the
## text is re-asked at most every REFRESH_S. Hidden off-site and whenever the world is hidden (map, title).
## Positions: each settlement is anchored at the unwrapped tile x of its site centre nearest the camera
## (seam-safe), minus the floating origin (main.chunks.origin_x/y).

const Defs = preload("res://sim/defs.gd")
const CD = preload("res://sim/civs/civ_defs.gd")
const P = preload("res://game/art/palette.gd")
const Px = preload("res://game/art/px.gd")
const Contract = preload("res://ui/contract.gd")       # lane ui-words: no name for a civ I have not met
const AD = preload("res://sim/army/army_defs.gd")       # lane war-l4: who is at war with whom
const MeView = preload("res://game/me_view.gd")
const OwnershipView = preload("res://game/ownership_view.gd")   # war-l6: the flag over a town a player keeps
const OwnMarks = preload("res://game/art/own_marks.gd")
const GameTheme = preload("res://ui/game_theme.gd")   # the HUD's theme: the hover note matches its tooltips
const CIV_ART := "res://game/art/civ_art.gd"   # loaded lazily (built by another lane)

const TPX := Defs.TILE_PX
const CHUNK := Defs.CHUNK_SIZE
const ROW_FOOT := 26             # px below a tile row's top where its things stand (same as object_layer)
const ENTER_MARGIN := 48         # tiles round the view: settlements start loading
const LEAVE_MARGIN := 72         # tiles round the view: settlements further out are released (hysteresis)
const ART_MARGIN := 192          # tiles round the view: a settlement's style art starts building (worker)
const REFRESH_S := 0.25          # visible-set refresh
const LAYOUT_S := 2.0            # layout re-ask (growth)
const SMOKE_HZ := 15.0
const VIEW_PAD := 160.0          # px round the view for culling (roofs above the foot, smoke)
const GLOW_LAYER := 2            # CanvasLayer: above the night grade (1), under the map (3) and HUD (4+)
const HOVER_LAYER := 2           # the hover note's screen-space CanvasLayer (added after the glow: drawn above it)
const DART_KEEP := 4             # lane ruins: derelict sets kept cached; beyond, the least recently used
                                 # that no town in range uses is dropped (rebuilt in ~30 ms if needed again)
const ABANDONED_MOD := Color(0.62, 0.6, 0.66, 1.0)   # an abandoned building without its own sprite: darkened
const PEOPLE_MIN_ZOOM := 0.5
const WALK_SPEED := 22.0         # px/s
const RUN_SPEED := 90.0          # px/s: people on their way home when a fight starts (lane war-l4)
const HURT := 1                  # a thing in a town with half its hit points gone, and one that is broken
const DOWN := 2
const BAR_BG := Color(0.07, 0.05, 0.09, 0.85)   # the health bars of army_view.gd
const BAR_FOE := Color(0.95, 0.22, 0.16)
const WALK_DWELL0 := 2.0         # s at the start of a route (indoors when it starts at a door)
const MAX_ROUTES_DOOR := 40
const MAX_ROUTES_FIELD := 10
const SMOKE_MAX := 40            # smoke sources per settlement
const PUFFS := 4                 # puffs per source
const EMIS := Color(1.18, 1.10, 0.96, 1.0)   # lit glass gain (the grade's own emissive gain)
const FIRE_SUM := 1.5        # one building's fire / lamp pools add up to at most this (a tower of small lamps is
                             # not six bonfires: alien towers and halls blew the screen out white)
const WHITE := Color(1, 1, 1, 1)
const DIRS := [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]

enum { S_ART, S_WARM, S_LAYOUT, S_BUILD, S_LIVE }

## One recorded batch of draws from one texture: [src Rect2, dst Rect2, Color] triples. `clip` = inset
## the UVs half a texel (atlas regions: no bleeding); light quads turn it off so UV spans 0..1.
class Batch extends Node2D:
	var tex: Texture2D
	var tex2: Texture2D          # lane ruins: the derelict atlas (items [src, dst, col, 1])
	var items: Array = []
	var clip := true
	func _draw() -> void:
		if tex == null:
			return
		for it in items:
			if it.size() > 3:
				if tex2 != null:
					draw_texture_rect_region(tex2, it[1], it[0], it[2], false, clip)
			else:
				draw_texture_rect_region(tex, it[1], it[0], it[2], false, clip)

## Chimney / fire smoke of one settlement: PUFFS rising, growing, fading puffs per source.
class Smoke extends Node2D:
	var pts := PackedVector2Array()
	var ph := PackedFloat32Array()
	var t := 0.0
	var col := Color(0.88, 0.86, 0.84, 1.0)
	var shade := Color(0.62, 0.62, 0.66, 1.0)
	func _draw() -> void:
		var n := pts.size()
		for i in n:
			var p: Vector2 = pts[i]
			var f: float = ph[i]
			for k in PUFFS:
				var age := fposmod(t * 0.32 + f + float(k) / PUFFS, 1.0)
				var a := (1.0 - age) * minf(age * 6.0, 1.0) * 0.62
				if a <= 0.02:
					continue
				var r := roundf(1.5 + age * 4.0)
				var c := Vector2(roundf(p.x + sin(age * 4.0 + f * 6.283) * 1.5 + age * 7.0), roundf(p.y - age * 30.0))
				draw_circle(c + Vector2(1, 1), r, Color(shade.r, shade.g, shade.b, a * 0.8))
				draw_circle(c, r - 0.5, Color(col.r, col.g, col.b, a))

## A style's art built on a worker thread (civ_art.build_style is pure).
class ArtJob extends RefCounted:
	var art
	var style := 0
	var out := {}
	var task := -1
	func run() -> void:
		out = art.build_style(style)

## Lane ruins: one (style, tech) derelict set built on a worker thread from the style's live art.
class DArtJob extends RefCounted:
	var art
	var style := 0
	var tech := 0
	var live := {}
	var out := {}
	var task := -1
	func run() -> void:
		out = art.build_derelict(style, tech, live)

## One settlement in range.
class Town extends RefCounted:
	var sid := -1
	var style := 0
	var sx := 0                  # site centre (wrapped tile x) and radius
	var sy := 0
	var r := 0
	var ux := 0                  # unwrapped tile x of the site centre nearest the camera
	var state := 0
	var warm: Array = []         # chunk Vector2i (wrapped) still to generate
	var art := {}
	var dart := {}               # lane ruins: the derelict set in use ({} none), key style * 8 + tech
	var dkey := -1
	var key := -1
	var nb := 0                  # lived-in buildings in the installed layout (walker quota)
	var job = null               # pending build (Dictionary) or null
	var ground: Batch
	var rows: Node2D
	var smoke: Smoke
	var glow: Node2D
	var emis: Batch
	var lit: Batch
	var fire: Batch
	var count := 0               # draw commands installed
	var box := Rect2()           # settlement-local px bounds of everything drawn
	var routes: Array = []       # [PackedVector2Array pts, PackedFloat32Array cum, hide_at_start: bool, dwell_end: float]
	var walkers: Array = []
	var quota := 0
	var people: Array = []       # person frame (v * 2 + f) -> [Rect2 region, Vector2 offset, Vector2 offset flipped]
	var on := false              # on screen (with VIEW_PAD)
	var d2 := 0.0                # squared tile distance to the camera
	var ms := 0.0                # main-thread build time (warm + layout + nodes)
	var warm_ms := 0.0
	var layout_ms := 0.0
	var layout_gen := 0          # chunks the first layout still had to generate (pre-warm misses)
	var nodes_ms := 0.0
	var first := true            # first build (counts as a first-sight build)
	var fight := false           # lane war-l4: soldiers fight here now: everybody is indoors
	var flag: Node2D             # war-l6: the flag of the player who keeps it, and who that is
	var holder := -1
	var hurt := 0                # what is broken in the installed (or pending) build, as a number (_hurt_key)

## Lane war-l4: health bars over the houses and walls of a town that are being torn down.
class Bars extends Node2D:
	var items: Array = []        # [x, y, half width, what is left 0..1] (settlement-local px)
	func _draw() -> void:
		for b: Array in items:
			var w: float = b[2]
			draw_rect(Rect2(b[0] - w - 1.0, b[1] - 1.0, 2.0 * w + 2.0, 4.0), BAR_BG)
			draw_rect(Rect2(b[0] - w, b[1], 2.0 * w * float(b[3]), 2.0), BAR_FOE)

## One pooled cosmetic walker. Its route's data is cached here (bind()) so the per-frame update reads
## only typed fields.
class Walker extends RefCounted:
	var spr: Sprite2D
	var town = null
	var slot := 0
	var route := 0
	var phase := 0.0
	var speed := WALK_SPEED
	var seg := 0
	var off := Vector2.ZERO
	var v := 0
	var frame := -1
	var flip := false
	var pos := Vector2.INF       # last position written to the sprite
	var run := -1.0              # lane war-l4: px left to run home in a fight, -1 = no fight
	var pts := PackedVector2Array()
	var cum := PackedFloat32Array()
	var n := 0
	var walk := 0.0              # seconds one way
	var dw1 := 0.0               # dwell at the far end (plaza / field)
	var period := 1.0
	var hide := false            # indoors while dwelling at the start (a door)
	func bind(routes: Array) -> void:
		route = route % maxi(routes.size(), 1)
		seg = 0
		if routes.is_empty():
			n = 0
			return
		var rt: Array = routes[route]
		pts = rt[0]
		cum = rt[1]
		n = pts.size()
		hide = rt[2]
		dw1 = rt[3]
		walk = cum[n - 1] / speed
		period = 2.0 * walk + WALK_DWELL0 + dw1
	## How far from home he is (px of his route) at time u of his round.
	func way(u: float) -> float:
		return clampf(minf(u - WALK_DWELL0, period - u), 0.0, walk) * speed

var main                         # game/main.gd (optional: tests set the fields below directly)
var me := 0                      # my player number (main pushes it)
var sim
var ysort: Node2D
var origin_x := 0.0
var origin_y := 0.0
var zoom := 2.0
var darkness := 0.0
var budget_usec := 1500          # per-frame build budget (pre-warm chunks are ~6 ms each: one per frame, at most)
var mouse_local := Vector2.INF   # tests / tools: the hover point in layer-local px (INF = the real mouse)

# counters (bench / tests)
var settlements_drawn := 0
var items_drawn := 0
var people_active := 0
var last_build_ms := 0.0         # main-thread first-sight build of the last settlement (warm + layout + nodes)
var worst_build_ms := 0.0
var worst_frame_ms := 0.0        # worst single frame of this layer's work (budgeted steps)
var builds := 0                  # first-sight builds installed
var rebuilds := 0                # rebuilds queued because a settlement's layout.key changed (growth)
var art_ms := {}                 # style -> worker build ms
var dart_ms := {}                # lane ruins: style * 8 + tech -> derelict set worker build ms
var dart_up_ms := {}             # ... and its main-thread texture upload ms
var dart_waits := 0              # frames a build job waited for its derelict set
var chunks_warmed := 0

var _art_script = null
var _towns := {}                 # sid -> Town
var _order: Array = []           # Towns nearest first
var _walkers: Array = []
var _free_walkers: Array = []
var _pool_ground: Array = []
var _pool_rows: Array = []
var _pool_batches: Array = []
var _pool_glow: Array = []
var _glow_layer: CanvasLayer
var _glow_root: Node2D
var _mat_emis: ShaderMaterial
var _mat_lit: ShaderMaterial
var _mat_fire: ShaderMaterial
var _white: ImageTexture
var _vt := 0.0                   # view time (s): people, smoke
var _refresh_t := 99.0
var _layout_t := 0.0
var _smoke_t := 0.0
var _last_cam := Vector2i(1 << 30, 0)
var _cam_t := Vector2i.ZERO      # camera centre tile (unwrapped x)
var _view := Rect2()             # view in local px (origin applied)
var _gen_seen := -1              # world.gen_count last frame (the streamer's generation activity)
var _gen_skips := 0
var _glow_s := -1.0
var _zoom_seen := -1.0
var _setup := false
var _hover_layer: CanvasLayer
var _hover_box: PanelContainer
var _hover_label: Label
var _hover_sid := -1             # settlement under the mouse (-1 none)
var _hover_tile := Vector2i(1 << 30, 0)
var _hover_t := 99.0             # s since the text was last asked
var _hover_at := Vector2.INF     # last screen point the note was placed for
var _fight_layer: CanvasLayer    # lane war-l4: the line over the plaza of a town that is fought over
var _fight_box: PanelContainer
var _fight_label: Label
var _fight_tw: Town = null       # ... of this town
var _fight_px := Vector2.ZERO    # ... the middle of its plaza (settlement-local px)
var _fight_t := 99.0
var _fights := false             # a town in range is fought over or still shows damage
var _bars: Bars
var _walk_vt := 0.0              # view time of the last walker update
static var _art_jobs := {}       # style -> ArtJob in flight (shared by every layer)
static var _dart_jobs := {}      # style * 8 + tech -> DArtJob in flight (shared by every layer)
static var _dart_lru: Array = [] # derelict set keys this layer type built or used, least recent first
var _dart_asked := {}            # sid -> true: a fallen settlement's derelict set was asked for ahead
var _counts := {}                # civ_art variant counts (RUIN_SHAPES ...), read once

func _ready() -> void:
	set_process(true)
	_art_lib()                   # parse civ_art.gd with the game's loading, not at first sight

func _setup_once() -> void:
	if _setup:
		return
	_setup = true
	_glow_layer = CanvasLayer.new()
	_glow_layer.layer = GLOW_LAYER
	_glow_layer.follow_viewport_enabled = true
	_glow_layer.visible = false
	add_child(_glow_layer)
	_glow_root = Node2D.new()
	_glow_layer.add_child(_glow_root)
	var img := Image.create(1, 1, false, Image.FORMAT_RGBA8)
	img.fill(Color(1, 1, 1, 1))
	_white = ImageTexture.create_from_image(img)
	var se := Shader.new()
	se.code = SHADER_EMIS
	_mat_emis = ShaderMaterial.new()
	_mat_emis.shader = se
	var sl := Shader.new()
	sl.code = SHADER_LIGHT
	_mat_lit = ShaderMaterial.new()
	_mat_lit.shader = sl
	_mat_lit.set_shader_parameter("flicker", 0.03)
	_mat_fire = ShaderMaterial.new()
	_mat_fire.shader = sl
	_mat_fire.set_shader_parameter("flicker", 0.14)
	for i in CD.PEOPLE_MAX_VIEW:
		var w := Walker.new()
		_walkers.append(w)
		_free_walkers.append(w)
	# the hover note: the HUD's GameTooltip parchment + its pixel font, screen space, above the glow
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
	_hover_box.theme_type_variation = &"GameTooltip"
	_hover_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(_hover_box)
	_hover_label = Label.new()
	GameTheme.set_font(_hover_label, 1)
	_hover_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_hover_box.add_child(_hover_label)
	# lane war-l4: the line over a plaza, in the same dress
	_fight_layer = CanvasLayer.new()
	_fight_layer.layer = HOVER_LAYER
	_fight_layer.visible = false
	add_child(_fight_layer)
	var root2 := Control.new()
	root2.set_anchors_preset(Control.PRESET_FULL_RECT)
	root2.mouse_filter = Control.MOUSE_FILTER_IGNORE
	GameTheme.apply(root2)
	_fight_layer.add_child(root2)
	_fight_box = PanelContainer.new()
	_fight_box.theme_type_variation = &"GameTooltip"
	_fight_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root2.add_child(_fight_box)
	_fight_label = Label.new()
	GameTheme.set_font(_fight_label, 1)
	_fight_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_fight_box.add_child(_fight_label)

## Lit window glass at its daylight colour (the grade's emissive path for the colony's windows): the
## vertex colour is the gain, alpha x strength the blend.
const SHADER_EMIS := """shader_type canvas_item;
uniform float strength = 0.0;
varying vec4 v_col;
void vertex() { v_col = COLOR; }
void fragment() {
	vec4 c = texture(TEXTURE, UV);
	COLOR = vec4(c.rgb * v_col.rgb, c.a * v_col.a * strength);
}
"""

## Additive light pool over a quad: brightens what is under it (the graded screen, so dark gaps stay
## dark: light, not a sticker) plus a little of the light's own colour at the core. Vertex colour = light
## colour (rgb) and strength (a); UV 0..1 over the quad = radial falloff.
const SHADER_LIGHT := """shader_type canvas_item;
render_mode blend_add;
uniform sampler2D screen_tex : hint_screen_texture, filter_nearest;
uniform float strength = 0.0;
uniform float flicker = 0.0;
varying vec4 v_col;
varying vec2 v_world;
void vertex() {
	v_col = COLOR;
	v_world = (MODEL_MATRIX * vec4(VERTEX, 0.0, 1.0)).xy;
}
void fragment() {
	float d = length(UV * 2.0 - 1.0);
	float a = 1.0 - smoothstep(0.0, 1.0, d);   // broad, soft edge: no rim at the quad
	float f = 1.0 + flicker * (sin(TIME * 11.0 + v_world.x * 0.004) * 0.5 + sin(TIME * 17.3 + v_world.y * 0.005) * 0.5);
	float s = v_col.a * strength * f;
	vec3 scr = texture(screen_tex, SCREEN_UV).rgb;
	COLOR = vec4((scr * v_col.rgb * 1.5 * a + v_col.rgb * a * a * a * 0.25) * s, 1.0);
}
"""

# --- Frame ------------------------------------------------------------------------------------------

## Pull what main knows (sim, y-sort parent, floating origin, zoom, night darkness).
func _pull() -> void:
	if main == null:
		return
	sim = main.sim
	if ysort == null:
		ysort = main.ysort
	zoom = main.zoom
	if main.night != null:
		darkness = main.night.darkness
	var ox: float = main.chunks.origin_x
	var oy: float = main.chunks.origin_y
	if ox != origin_x or oy != origin_y:
		set_origin(ox, oy)

## Per frame (main calls it next to chunks.update_view): camera centre in unwrapped world px + the view
## size in world px.
func update_view(cam_ux: float, cam_y: float, vp: Vector2, delta: float) -> void:
	_setup_once()
	_pull()
	if sim == null or sim.civs == null or ysort == null:
		return
	var t0 := Time.get_ticks_usec()
	if not sim.paused:
		_vt += delta
	_cam_t = Vector2i(floori(cam_ux / TPX), floori(cam_y / TPX))
	_view = Rect2(cam_ux - vp.x * 0.5 - origin_x, cam_y - vp.y * 0.5 - origin_y, vp.x, vp.y).grow(VIEW_PAD)
	_refresh_t += delta
	_layout_t += delta
	var moved := absi(_cam_t.x - _last_cam.x) >= CHUNK or absi(_cam_t.y - _last_cam.y) >= CHUNK
	if _refresh_t >= REFRESH_S or moved:
		_refresh_t = 0.0
		_refresh(vp)
	if _layout_t >= LAYOUT_S:
		_layout_t = 0.0
		_reask()
	_update_fight(delta)
	_work(t0)
	_cull()
	_update_walkers()
	_smoke_t += delta
	if _smoke_t >= 1.0 / SMOKE_HZ:
		_smoke_t = 0.0
		for tw: Town in _order:
			if tw.on and tw.smoke != null and not tw.smoke.pts.is_empty():
				tw.smoke.t = _vt
				tw.smoke.queue_redraw()
	_update_glow()
	_update_hover(delta)
	worst_frame_ms = maxf(worst_frame_ms, (Time.get_ticks_usec() - t0) / 1000.0)

func _process(_d: float) -> void:
	# Under the map / title main stops calling update_view and hides the world: hide our CanvasLayers too.
	if _glow_layer != null and _glow_layer.visible and not is_visible_in_tree():
		_glow_layer.visible = false
	if _hover_layer != null and _hover_layer.visible and not is_visible_in_tree():
		_hover_layer.visible = false
		_hover_sid = -1
		_hover_tile = Vector2i(1 << 30, 0)
	if _fight_layer != null and _fight_layer.visible and not is_visible_in_tree():
		_fight_layer.visible = false

func set_origin(ox: float, oy: float) -> void:
	origin_x = ox
	origin_y = oy
	for tw: Town in _order:
		_place(tw)

func _anchor(tw: Town) -> Vector2:
	return Vector2(float(tw.ux * TPX) - origin_x, float(tw.sy * TPX) - origin_y)

func _place(tw: Town) -> void:
	var p := _anchor(tw)
	if tw.ground != null:
		tw.ground.position = p
	if tw.rows != null:
		tw.rows.position = p
	if tw.glow != null:
		tw.glow.position = p

# --- Visible set ------------------------------------------------------------------------------------

func _refresh(vp: Vector2) -> void:
	_last_cam = _cam_t
	var civs = sim.civs
	var vw := int(ceil(vp.x / TPX)) + 2
	var vh := int(ceil(vp.y / TPX)) + 2
	var x0 := _cam_t.x - vw / 2
	var y0 := _cam_t.y - vh / 2
	var keep := {}
	for sid in civs.settlements_in_rect(x0 - LEAVE_MARGIN, y0 - LEAVE_MARGIN, mini(vw + 2 * LEAVE_MARGIN, Defs.WORLD_W), vh + 2 * LEAVE_MARGIN):
		keep[sid] = true
	for sid in _towns.keys():
		if not keep.has(sid):
			_release(_towns[sid])
	for sid in civs.settlements_in_rect(x0 - ART_MARGIN, y0 - ART_MARGIN, mini(vw + 2 * ART_MARGIN, Defs.WORLD_W), vh + 2 * ART_MARGIN):
		var civ := int(civs.sets[sid].civ)
		var style := int(civs.civs[civ].style)
		_request_art(style)
		# lane ruins: a fallen civ's settlement asks for its derelict set ahead (once the live art is in)
		if not _dart_asked.has(sid) and civs.life != null and not civs.held.has(sid) and not civs.life.alive(civ):
			if _request_dart(style, int(civs.settlement(sid).tech)):
				_dart_asked[sid] = true
	for sid in civs.settlements_in_rect(x0 - ENTER_MARGIN, y0 - ENTER_MARGIN, mini(vw + 2 * ENTER_MARGIN, Defs.WORLD_W), vh + 2 * ENTER_MARGIN):
		if not _towns.has(sid):
			_add(sid)
	# anchors (nearest copy to the camera), distances, order
	for tw: Town in _order:
		var ux: int = _cam_t.x + Defs.wrap_dx(tw.sx, posmod(_cam_t.x, Defs.WORLD_W))
		if ux != tw.ux:
			tw.ux = ux
			_place(tw)
		var dx := float(tw.ux - _cam_t.x)
		var dy := float(tw.sy - _cam_t.y)
		tw.d2 = dx * dx + dy * dy
		_fly(tw)
	_order.sort_custom(func(a: Town, b: Town): return a.d2 < b.d2)
	_assign_people()

func _add(sid: int) -> void:
	var s: Dictionary = sim.civs.sets[sid]
	var tw := Town.new()
	tw.sid = sid
	tw.sx = int(s.x)
	tw.sy = int(s.y)
	tw.r = int(s.r)
	tw.style = int(sim.civs.civs[s.civ].style)
	tw.ux = _cam_t.x + Defs.wrap_dx(tw.sx, posmod(_cam_t.x, Defs.WORLD_W))
	# chunks under the site (+1 tile), generated ahead of the first layout
	var r := tw.r + 1
	var world = sim.world
	for cy in range(maxi(floori(float(tw.sy - r) / CHUNK), 0), mini(floori(float(tw.sy + r) / CHUNK), Defs.WORLD_HEIGHT_CHUNKS - 1) + 1):
		for cx in range(floori(float(tw.sx - r) / CHUNK), floori(float(tw.sx + r) / CHUNK) + 1):
			var wcx := posmod(cx, Defs.WORLD_WIDTH_CHUNKS)
			if not world.has_chunk(wcx, cy):
				tw.warm.append(Vector2i(wcx, cy))
	tw.state = S_ART
	_towns[sid] = tw
	_order.append(tw)
	_request_art(tw.style)

## war-l6: the flag of the player who keeps this town, on a pole at the corner of its plaza.
const FLAG_POLE := 46
func _fly(tw: Town) -> void:
	var ht = sim.get("held_towns")
	var pid: int = ht.holder(tw.sid) if ht != null and tw.rows != null else -1
	if pid != tw.holder:
		tw.holder = pid
		if tw.flag != null:
			tw.flag.free()
			tw.flag = null
		if pid >= 0:
			var z: Array = sim.civs.layout(tw.sid).plaza
			var l := _local(tw, int(z[0]), int(z[1]) + 1)
			tw.flag = Node2D.new()
			tw.flag.name = "TownFlag"
			tw.flag.position = Vector2(l) * TPX
			tw.flag.add_child(OwnershipView.make_pole(Vector2(0, -FLAG_POLE), FLAG_POLE))
			var f := Sprite2D.new()
			f.texture = OwnMarks.player_flag(MeView.color(sim, pid))
			f.position = OwnershipView.pin_flag(f, Vector2(0, -FLAG_POLE))
			tw.flag.add_child(f)
			tw.rows.add_child(tw.flag)
	if tw.flag != null:
		tw.flag.get_child(1).scale = Vector2.ONE * OwnershipView.mark_k(zoom, 3)

func _release(tw: Town) -> void:
	if tw.flag != null:
		tw.flag.free()
		tw.flag = null
		tw.holder = -1
	_towns.erase(tw.sid)
	_order.erase(tw)
	for w: Walker in tw.walkers:
		_free_walker(w)
	tw.walkers.clear()
	_clear_nodes(tw)
	if tw.ground != null:
		tw.ground.visible = false
		tw.ground.tex = null
		tw.ground.tex2 = null
		_pool_ground.append(tw.ground)
		tw.ground = null
	if tw.rows != null:
		tw.rows.visible = false
		tw.smoke.pts = PackedVector2Array()
		tw.smoke.ph = PackedFloat32Array()
		tw.smoke.queue_redraw()
		_pool_rows.append([tw.rows, tw.smoke])
		tw.rows = null
		tw.smoke = null
	if tw.glow != null:
		tw.glow.visible = false
		_pool_glow.append([tw.glow, tw.emis, tw.lit, tw.fire])
		tw.glow = null
	tw.job = null

## Drop everything (new world / load).
func reset() -> void:
	for tw: Town in _order.duplicate():
		_release(tw)
	_towns.clear()
	_order.clear()
	_dart_asked.clear()
	_fight_tw = null
	_fight_t = 99.0
	_refresh_t = 99.0
	_last_cam = Vector2i(1 << 30, 0)
	settlements_drawn = 0
	items_drawn = 0
	_hover_sid = -1
	_hover_tile = Vector2i(1 << 30, 0)
	if _hover_layer != null:
		_hover_layer.visible = false

# --- Art ------------------------------------------------------------------------------------------------

func _art_lib():
	if _art_script == null and ResourceLoader.exists(CIV_ART):
		_art_script = load(CIV_ART)
	return _art_script

func _request_art(style: int) -> void:
	var lib = _art_lib()
	if lib == null or lib._cache.has(style) or _art_jobs.has(style):
		return
	var j := ArtJob.new()
	j.art = lib
	j.style = style
	j.task = WorkerThreadPool.add_task(j.run, false, "civ art")
	_art_jobs[style] = j

## The style's art when ready ({} while its worker build runs).
func _art_ready(style: int) -> Dictionary:
	var lib = _art_lib()
	if lib == null:
		return {}
	if lib._cache.has(style):
		return lib._cache[style]
	var j: ArtJob = _art_jobs.get(style)
	if j == null:
		_request_art(style)
		return {}
	if not WorkerThreadPool.is_task_completed(j.task):
		return {}
	WorkerThreadPool.wait_for_task_completion(j.task)
	_art_jobs.erase(style)
	var d: Dictionary = j.out
	if d.is_empty() or not d.has("image"):
		return {}
	d["tex"] = ImageTexture.create_from_image(d["image"])
	if d.has("glow"):
		d["gtex"] = ImageTexture.create_from_image(d["glow"])
	art_ms[style] = d.get("ms", 0.0)
	lib._cache[style] = d
	return d

## Block until every requested style is built (tests, screenshots).
func _art_wait() -> void:
	for style in _art_jobs.keys():
		var j: ArtJob = _art_jobs[style]
		WorkerThreadPool.wait_for_task_completion(j.task)
		j.task = -1
		var d: Dictionary = j.out
		_art_jobs.erase(style)
		if not d.is_empty():
			d["tex"] = ImageTexture.create_from_image(d["image"])
			if d.has("glow"):
				d["gtex"] = ImageTexture.create_from_image(d["glow"])
			art_ms[style] = d.get("ms", 0.0)
			_art_lib()._cache[style] = d

# --- Derelict art (lane ruins) ---------------------------------------------------------------------------

## Start the (style, tech) derelict set on a worker. False while the style's live art is not in yet (it is
## the input) or civ_art has no derelict sets; true when cached, in flight or started.
func _request_dart(style: int, tech: int) -> bool:
	var lib = _art_lib()
	if lib == null or not _lib_has("build_derelict"):
		return false
	tech = clampi(tech, 0, CD.TECH_MAX)
	var k := style * 8 + tech
	if lib._dcache.has(k) or _dart_jobs.has(k):
		return true
	if not lib._cache.has(style):
		_request_art(style)
		return false
	var j := DArtJob.new()
	j.art = lib
	j.style = style
	j.tech = tech
	j.live = lib._cache[style]
	j.task = WorkerThreadPool.add_task(j.run, false, "civ derelict art")
	_dart_jobs[k] = j
	return true

## The (style * 8 + tech) derelict set when ready ({} while it builds): uploaded here, on the main thread.
func _dart_ready(k: int) -> Dictionary:
	var lib = _art_lib()
	if lib == null:
		return {}
	if lib._dcache.has(k):
		return _adopt(lib._dcache[k])
	var j: DArtJob = _dart_jobs.get(k)
	if j == null:
		_request_dart(k / 8, k % 8)
		return {}
	if not WorkerThreadPool.is_task_completed(j.task):
		return {}
	WorkerThreadPool.wait_for_task_completion(j.task)
	_dart_jobs.erase(k)
	return _dart_take(k, j.out)

func _dart_take(k: int, d: Dictionary) -> Dictionary:
	if d.is_empty() or not d.has("image"):
		return {}
	var tu := Time.get_ticks_usec()
	d["tex"] = ImageTexture.create_from_image(d["image"])
	dart_up_ms[k] = (Time.get_ticks_usec() - tu) / 1000.0
	dart_ms[k] = d.get("ms", 0.0)
	_art_lib()._dcache[k] = d
	_dart_touch(k)
	_dart_trim()
	return _adopt(d)

func _dart_touch(k: int) -> void:
	_dart_lru.erase(k)
	_dart_lru.append(k)

## Keep at most DART_KEEP derelict sets cached: drop the least recently used ones no town in range uses
## (towns hold their own reference, so nothing drawn ever loses its texture).
func _dart_trim() -> void:
	var cache: Dictionary = _art_lib()._dcache
	if cache.size() <= DART_KEEP:
		return
	var used := {}
	for tw: Town in _order:
		used[tw.dkey] = true
		if tw.job != null:
			used[int(tw.job.dk)] = true
	var i := 0
	while cache.size() > DART_KEEP and i < _dart_lru.size():
		var k: int = _dart_lru[i]
		if used.has(k) or not cache.has(k):
			i += 1
			continue
		cache.erase(k)
		_dart_lru.remove_at(i)

## Mark a derelict set's sprites (the layer draws them from its second texture).
static func _adopt(d: Dictionary) -> Dictionary:
	if not d.has("tagged"):
		for n: String in d.sprites:
			d.sprites[n]["d"] = true
		d["tagged"] = true
	return d

## Block until every requested derelict set is built (tests, screenshots).
func _dart_wait() -> void:
	for k in _dart_jobs.keys():
		var j: DArtJob = _dart_jobs[k]
		WorkerThreadPool.wait_for_task_completion(j.task)
		_dart_jobs.erase(k)
		_dart_take(k, j.out)

## The job's derelict set is in place (or none is needed): the job may run. Otherwise it waits (the old
## draws stay up) and the set is asked for.
func _dart_for(tw: Town) -> bool:
	var dk: int = tw.job.dk
	if dk < 0 or tw.dkey == dk:
		return true
	var d := _dart_ready(dk)
	if d.is_empty():
		dart_waits += 1
		return false
	tw.dart = d
	tw.dkey = dk
	_dart_touch(dk)
	return true

## A sprite by name: the derelict set first (its names never clash with the live atlas), then the live art.
func _sp(tw: Town, name: String) -> Dictionary:
	if not tw.dart.is_empty():
		var d = tw.dart.sprites.get(name)
		if d != null:
			return d
	return tw.art.sprites.get(name, {})

## civ_art has static func `name` (read once).
func _lib_has(name: String) -> bool:
	var k := "fn:" + name
	if not _counts.has(k):
		var ok := false
		var lib = _art_lib()
		if lib != null:
			for m: Dictionary in lib.get_script_method_list():
				if String(m.name) == name:
					ok = true
					break
		_counts[k] = ok
	return _counts[k]

## civ_art's variant count `name` (>= 1; 1 when civ_art has none).
func _count(name: String) -> int:
	if not _counts.has(name):
		var lib = _art_lib()
		var v = lib.get(name) if lib != null else null
		_counts[name] = maxi(int(v), 1) if v != null else 1
	return _counts[name]

# --- Work (budgeted) ------------------------------------------------------------------------------------

## One step at a time, nearest settlement first, until the budget is spent. Generating a chunk (~6 ms)
## or a first layout (1-15 ms once warm) is one indivisible step: at most one per frame, never in a frame
## that already spent time here, and chunk warming waits while the streamer generates.
func _work(t_frame: int) -> void:
	var world = sim.world
	var gen_now: int = world.gen_count
	var streamer_busy := _gen_seen >= 0 and gen_now != _gen_seen
	var heavy_done := false
	for tw: Town in _order:
		if Time.get_ticks_usec() - t_frame >= budget_usec:
			break
		var t1 := Time.get_ticks_usec()
		match tw.state:
			S_ART, S_WARM:
				if tw.art.is_empty():
					tw.art = _art_ready(tw.style)
				if not tw.warm.is_empty():
					if heavy_done or (streamer_busy and _gen_skips < 3):
						_gen_skips += 1
						continue
					_gen_skips = 0
					var k: Vector2i = tw.warm.pop_back()
					if not world.has_chunk(k.x, k.y):
						world.get_chunk(k.x, k.y)
						chunks_warmed += 1
						heavy_done = true
					tw.warm_ms += (Time.get_ticks_usec() - t1) / 1000.0
					continue
				if tw.art.is_empty():
					continue
				tw.state = S_LAYOUT
				continue
			S_LAYOUT:
				if heavy_done:
					continue
				var g0: int = world.gen_count
				var lay: Dictionary = sim.civs.layout(tw.sid)
				tw.layout_ms += (Time.get_ticks_usec() - t1) / 1000.0
				tw.layout_gen += world.gen_count - g0
				heavy_done = true
				if lay.is_empty():
					tw.state = S_LIVE
					continue
				tw.key = int(lay.key)
				tw.job = _new_job(tw, lay)
				tw.state = S_BUILD
			S_BUILD, S_LIVE:
				if tw.job == null:
					continue
				if int(tw.job.dk) >= 0 and tw.dkey != int(tw.job.dk):
					# the derelict set's upload is this frame's one heavy step (never stacked on a chunk,
					# a layout or another upload); the job's build steps start next frame
					if heavy_done or not _dart_for(tw):
						continue
					heavy_done = true
					continue
				var done := _step_job(tw, t_frame)
				tw.nodes_ms += (Time.get_ticks_usec() - t1) / 1000.0
				if done:
					_install(tw)
					if tw.first:
						tw.first = false
						tw.ms = tw.warm_ms + tw.layout_ms + tw.nodes_ms
						last_build_ms = tw.ms
						worst_build_ms = maxf(worst_build_ms, tw.ms)
						builds += 1
					tw.state = S_LIVE
					_assign_people()
	_gen_seen = world.gen_count

## Finish every pending step now (tests, screenshots).
func flush() -> void:
	_setup_once()
	_pull()
	_art_wait()
	var guard := 0
	while pending() > 0 and guard < 100000:
		guard += 1
		_gen_seen = -1
		var saved := budget_usec
		budget_usec = 1 << 30
		for tw: Town in _order:
			match tw.state:
				S_ART, S_WARM:
					if tw.art.is_empty():
						tw.art = _art_ready(tw.style)
					var t1 := Time.get_ticks_usec()
					while not tw.warm.is_empty():
						var k: Vector2i = tw.warm.pop_back()
						if not sim.world.has_chunk(k.x, k.y):
							sim.world.get_chunk(k.x, k.y)
							chunks_warmed += 1
					tw.warm_ms += (Time.get_ticks_usec() - t1) / 1000.0
					if tw.art.is_empty():
						_art_wait()
						tw.art = _art_ready(tw.style)
						if tw.art.is_empty():
							tw.state = S_LIVE      # no art (civ_art missing): nothing to draw
							continue
					tw.state = S_LAYOUT
		_work(Time.get_ticks_usec())
		_dart_wait()
		budget_usec = saved
	_cull()
	_assign_people()

## Settlements still loading or rebuilding.
func pending() -> int:
	var n := 0
	for tw: Town in _order:
		if tw.state != S_LIVE or tw.job != null:
			n += 1
	return n

## Re-ask the layout of every built settlement (cached in sim.civs: cheap unless it grew).
func _reask() -> void:
	for tw: Town in _order:
		if tw.state != S_LIVE or tw.job != null or tw.art.is_empty():
			continue
		var lay: Dictionary = sim.civs.layout(tw.sid)
		if not lay.is_empty() and int(lay.key) != tw.key:
			tw.key = int(lay.key)
			tw.job = _new_job(tw, lay)
			rebuilds += 1

# --- Build jobs ---------------------------------------------------------------------------------------

func _new_job(tw: Town, lay: Dictionary) -> Dictionary:
	var ruins := bool(lay.get("ruins", false))
	var shrunk: bool = not ruins and int(lay.get("occupied", lay.buildings.size())) < lay.buildings.size()
	var tech := clampi(int(lay.get("tech", 0)), 0, CD.TECH_MAX)
	var down := {} if ruins else _broken(tw.sid)       # lane war-l4: what a fight broke, drawn with the ruins' art
	tw.hurt = _hurt_key(down)
	var dk := tw.style * 8 + tech if (ruins or shrunk or not down.is_empty()) and _lib_has("build_derelict") else -1
	if dk >= 0:
		_request_dart(tw.style, tech)
	return {"lay": lay, "phase": 0, "i": 0, "ground": [], "rows": {}, "emis": [], "lit": [], "fire": [],
		"smoke": PackedVector2Array(), "sph": PackedFloat32Array(), "box": Rect2(), "boxed": false,
		"roads": {}, "walls": {}, "doors": [], "par": {}, "q": [], "qh": 0, "routes": [], "count": 0,
		"dk": dk, "down": down, "ruins": ruins, "shrunk": shrunk, "wear": {}, "lived": {}, "burn": _burn_spots(tw, lay) if ruins else []}

## A fallen town burned round 0-2 spots (hashed buildings of its layout): [local tile centre, radius^2].
func _burn_spots(tw: Town, lay: Dictionary) -> Array:
	var out := []
	var n: int = lay.buildings.size()
	if n == 0:
		return out
	var k := Px.hash3(tw.sid, 11, 9137) % 5                  # 0: no fire, 1-2: one spot, 3-4: two
	for f in (0 if k == 0 else (1 if k < 3 else 2)):
		var h := Px.hash3(tw.sid, f, 9151)
		var b: Array = lay.buildings[h % n]
		var sz: Vector2i = CD.ROLE_SIZE.get(String(b[0]), Vector2i(2, 2))
		var r := 3 + (h >> 12) % 4                                # 3..6 tiles
		out.append([Vector2(_local(tw, int(b[1]), int(b[2]))) + Vector2(sz) * 0.5, float(r * r)])
	return out

func _local(tw: Town, tx: int, ty: int) -> Vector2i:
	return Vector2i(Defs.wrap_dx(tx, tw.sx), ty - tw.sy)

## Run one settlement's build job until the frame budget is spent. True when finished.
func _step_job(tw: Town, t_frame: int) -> bool:
	var job: Dictionary = tw.job
	var lay: Dictionary = job.lay
	var sprites: Dictionary = tw.art.sprites
	while true:
		if Time.get_ticks_usec() - t_frame >= budget_usec:
			return false
		var i: int = job.i
		match int(job.phase):
			0:   # lane ruins: a shrunk town's streets wear near its empty houses (lived-in ones keep theirs)
				if not bool(job.shrunk) or i >= lay.buildings.size():
					_next(job)
					continue
				var occ := int(lay.occupied)
				var wear: Dictionary = job.wear
				var lived: Dictionary = job.lived
				var e0 := mini(i + 16, lay.buildings.size())
				for j in range(i, e0):                 # (lived-in buildings are a prefix: marked first)
					var b: Array = lay.buildings[j]
					var bsz: Vector2i = CD.ROLE_SIZE.get(String(b[0]), Vector2i(2, 2))
					var bl := _local(tw, int(b[1]), int(b[2]))
					var g := 1 if j < occ else 2
					for yy in range(bl.y - g, bl.y + bsz.y + g):
						for xx in range(bl.x - g, bl.x + bsz.x + g):
							var pt0 := Vector2i(xx, yy)
							if j < occ:
								lived[pt0] = true
							elif not lived.has(pt0):
								wear[pt0] = true
				job.i = e0
			1:   # fields (4x3 tiles each)
				if i >= lay.fields.size():
					_next(job)
					continue
				var f: Array = lay.fields[i]
				var sp: Dictionary = sprites.get("ground/field/%d" % clampi(int(f[2]), 0, 2), {})
				if not sp.is_empty():
					var l := _local(tw, int(f[0]), int(f[1]))
					for yy in CD.FIELD_SIZE.y:
						for xx in CD.FIELD_SIZE.x:
							_ground(job, sp, Vector2((l.x + xx) * TPX, (l.y + yy) * TPX))
				job.i = i + 1
			2:   # roads (a slice per step)
				var roads: Array = lay.roads
				if i >= roads.size():
					_next(job)
					continue
				var rbase := "ground/road2" if int(lay.tech) >= 3 else "ground/road"
				var sp2: Dictionary = sprites.get(rbase, {}) if lay.get("roads_drawn", true) else {}   # camps: walk routes only
				var e := mini(i + 32, roads.size())
				for j in range(i, e):
					var rd: Array = roads[j]
					var l2 := _local(tw, int(rd[0]), int(rd[1]))
					job.roads[l2] = true
					if not sp2.is_empty():
						_street(tw, job, sp2, rbase, l2)
				job.i = e
			3:   # plaza
				var pz: Array = lay.get("plaza", [])
				if pz.size() >= 4:
					var sp3: Dictionary = sprites.get("ground/plaza", {}) if lay.get("plaza_paved", true) else {}
					var l3 := _local(tw, int(pz[0]), int(pz[1]))
					for yy in int(pz[3]):
						for xx in int(pz[2]):
							var pt := Vector2i(l3.x + xx, l3.y + yy)
							job.roads[pt] = true
							job.par[pt] = pt
							job.q.append(pt)
							if not sp3.is_empty():
								_street(tw, job, sp3, "ground/plaza", pt)
				_next(job)
			4:   # walls (one tile each; posts join their neighbours' halves)
				var walls: Array = lay.walls
				var wk := int(lay.get("wall_kind", 0))
				if walls.is_empty() or wk <= 0:
					_next(job)
					continue
				if i == 0 and job.walls.is_empty():
					for w: Array in walls:
						job.walls[_local(tw, int(w[0]), int(w[1]))] = String(w[2])
				if i >= walls.size():
					_next(job)
					continue
				var e2 := mini(i + 24, walls.size())
				var broken := bool(lay.get("ruins", false))
				for j in range(i, e2):
					if broken:
						_wall_ruin(tw, job, walls[j], wk)
					elif not job.down.is_empty() and job.down.has(Defs.tkey(int(walls[j][0]), int(walls[j][1]))):
						_wall_hurt(tw, job, walls[j], wk)
					else:
						_wall(tw, job, walls[j], wk)
				job.i = e2
			5:   # buildings
				if i >= lay.buildings.size():
					_next(job)
					continue
				_building(tw, job, lay.buildings[i], int(lay.tech), i)
				job.i = i + 1
			6:   # props
				if i >= lay.props.size():
					_next(job)
					continue
				if bool(lay.get("ruins", false)):
					_prop_ruin(tw, job, lay.props[i])
				else:
					_prop(tw, job, lay.props[i])
				job.i = i + 1
			7:   # BFS over the road tiles from the plaza (walker routes)
				var q: Array = job.q
				var par: Dictionary = job.par
				var roads2: Dictionary = job.roads
				var qh: int = job.qh
				var e3 := mini(qh + 64, q.size())
				while qh < e3:
					var c: Vector2i = q[qh]
					qh += 1
					for d: Vector2i in DIRS:
						var n := c + d
						if roads2.has(n) and not par.has(n):
							par[n] = c
							q.append(n)
				job.qh = qh
				if qh >= q.size():
					_next(job)
			8:   # routes: doors and fields to the plaza
				var doors: Array = job.doors
				var nd := mini(doors.size(), MAX_ROUTES_DOOR)
				var nf := mini(lay.fields.size(), MAX_ROUTES_FIELD)
				if i >= nd + nf:
					_next(job)
					continue
				if i < nd:
					_route_door(tw, job, doors[i])
				else:
					_route_field(tw, job, lay.fields[i - nd])
				job.i = i + 1
			_:
				return true
	return true

func _next(job: Dictionary) -> void:
	job.phase = int(job.phase) + 1
	job.i = 0

func _grow_box(job: Dictionary, r: Rect2) -> void:
	if not job.boxed:
		job.box = r
		job.boxed = true
	else:
		job.box = (job.box as Rect2).merge(r)

func _ground(job: Dictionary, sp: Dictionary, tl: Vector2) -> void:
	var rect: Rect2i = sp.rect
	var dst := Rect2(tl, Vector2(TPX, TPX))
	if sp.has("d"):
		job.ground.append([Rect2(Vector2(rect.position), Vector2(TPX, TPX)), dst, WHITE, 1])
	else:
		job.ground.append([Rect2(Vector2(rect.position), Vector2(TPX, TPX)), dst, WHITE])
	job.count += 1
	_grow_box(job, dst)

## One street tile (lane ruins): live; or, on a ruin's streets and a shrunk town's streets near its empty
## houses, worn ("<g>/w<v>": cracks, gaps, grass in the joints), on a ruin's overgrown patches overgrown
## ("<g>/o<v>") or gone; now and then a weed / young tree or debris standing on it. All hashed from the tile.
func _street(tw: Town, job: Dictionary, sp: Dictionary, base: String, l: Vector2i) -> void:
	var ruins: bool = job.ruins
	if not ruins and not (job.wear as Dictionary).has(l):
		_ground(job, sp, Vector2(l * TPX))
		return
	var h := Px.hash3(l.x, l.y, tw.sid * 7 + 6)
	if not ruins and (h >> 21) % 5 < 2:        # a shrunk town's wear zone: two tiles in five still clean
		_ground(job, sp, Vector2(l * TPX))     # (a ragged edge, not a line)
		return
	var v := (h >> 4) % _count("WEAR_N")
	var plant := 7                             # % of tiles with a weed, then % with debris
	var junk := 4
	var name := base + "/w%d" % v
	if ruins and _overgrown(tw, l):
		name = "" if h % 5 < 2 else base + "/o%d" % v     # grass took it all / a few stones left
		plant = 30
	elif ruins:
		plant = 9
		junk = 9
	if name != "":
		var sw := _sp(tw, name)
		if not sw.is_empty():
			_ground(job, sw, Vector2(l * TPX))
		elif name.contains("/w"):
			_ground(job, sp, Vector2(l * TPX))  # (a civ_art without wear tiles: the live street)
	var r := (h >> 10) % 100
	var prop := ""
	if r < plant:
		prop = "prop/weeds/%d" % ((h >> 17) % _count("WEEDS_N"))
	elif r < plant + junk:
		prop = "prop/debris/%d" % ((h >> 17) % _count("DEBRIS_N"))
	if prop != "":
		var ps := _sp(tw, prop)
		if not ps.is_empty():
			_sprite(job, l.y, ps, Vector2((l.x + 0.5) * TPX, (l.y + 1) * TPX))

## One standing sprite sorted at the foot line `fy` (settlement-local px; a tile row's is
## row * TPX + ROW_FOOT): recorded relative to that line, one batch per distinct line.
func _stand(job: Dictionary, fy: int, src: Rect2, dst: Rect2, col: Color = WHITE, derelict: bool = false) -> void:
	var rr = job.rows.get(fy)
	if rr == null:
		rr = []
		job.rows[fy] = rr
	if derelict:
		rr.append([src, Rect2(dst.position - Vector2(0, fy), dst.size), col, 1])
	else:
		rr.append([src, Rect2(dst.position - Vector2(0, fy), dst.size), col])
	job.count += 1
	_grow_box(job, dst)

func _sprite(job: Dictionary, row: int, sp: Dictionary, foot: Vector2, fy_add: int = 0, col: Color = WHITE) -> Rect2:
	var rect: Rect2i = sp.rect
	var dst := Rect2(foot - Vector2(sp.origin), Vector2(rect.size))
	_stand(job, row * TPX + ROW_FOOT + fy_add, Rect2(rect), dst, col, sp.has("d"))
	return dst

func _wall(tw: Town, job: Dictionary, w: Array, wk: int) -> void:
	var sprites: Dictionary = tw.art.sprites
	var l := _local(tw, int(w[0]), int(w[1]))
	var part := String(w[2])
	var foot := Vector2((l.x + 0.5) * TPX, (l.y + 1) * TPX)
	var base := "wall/%d/" % wk
	if part == "post":
		var walls: Dictionary = job.walls
		var sh: Dictionary = sprites.get(base + "h", {})
		if not sh.is_empty():
			var rect: Rect2i = sh.rect
			var o: Vector2 = Vector2(sh.origin)
			var half := rect.size.x / 2
			if walls.has(l + Vector2i(-1, 0)):
				_stand(job, l.y * TPX + ROW_FOOT, Rect2(Vector2(rect.position), Vector2(half, rect.size.y)), Rect2(foot - o, Vector2(half, rect.size.y)))
			if walls.has(l + Vector2i(1, 0)):
				_stand(job, l.y * TPX + ROW_FOOT, Rect2(Vector2(rect.position.x + half, rect.position.y), Vector2(rect.size.x - half, rect.size.y)),
					Rect2(foot - o + Vector2(half, 0), Vector2(rect.size.x - half, rect.size.y)))
		if walls.has(l + Vector2i(0, 1)):
			var sv: Dictionary = sprites.get(base + "v", {})
			if not sv.is_empty():
				_sprite(job, l.y, sv, foot)
			# the v tile below raises its top over this post's front face: sort the post just after it
			var spp: Dictionary = sprites.get(base + "post", {})
			if not spp.is_empty():
				_sprite(job, l.y + 1, spp, foot, 1)
			return
	var sp: Dictionary = sprites.get(base + part, {})
	if not sp.is_empty():
		_sprite(job, l.y, sp, foot)

## Building `idx` of the layout: lived in (door = walker routes, glass glow, smoke), abandoned (index >=
## layout.occupied: its derelict "/a" sprite at the same place; nothing lit, nobody home) or a ruin.
func _building(tw: Town, job: Dictionary, b: Array, tech: int, idx: int) -> void:
	var lay: Dictionary = job.lay
	var role := String(b[0])
	var name := "%s/%d" % [role, tech]
	var sprites: Dictionary = tw.art.sprites
	var sz: Vector2i = CD.ROLE_SIZE.get(role, Vector2i(2, 2))
	var l := _local(tw, int(b[1]), int(b[2]))
	var foot := Vector2((l.x + sz.x * 0.5) * TPX, (l.y + sz.y) * TPX)
	var row := l.y + sz.y - 1
	var ruins := bool(lay.get("ruins", false)) or int(job.down.get(Defs.tkey(int(b[1]), int(b[2])), 0)) == DOWN
	if ruins:
		var sr := _ruin_sprite(tw, job, name, l, sz)
		if not sr.is_empty():
			_sprite(job, row, sr, foot)
			return
	var sp: Dictionary = sprites.get(name, {})
	if ruins or idx >= int(lay.get("occupied", 1 << 30)):
		var sa := _sp(tw, name + "/a")
		if not sa.is_empty():
			_sprite(job, row, sa, foot)
		elif not sp.is_empty():
			_sprite(job, row, sp, foot, 0, ABANDONED_MOD)
		return
	job.doors.append([foot, Vector2i(l.x + sz.x / 2, l.y + sz.y)])
	if sp.is_empty():
		return
	var dst := _sprite(job, row, sp, foot)
	_lights_of(tw, job, sp, dst, foot)

## A ruin's sprite (lane ruins): its collapse shape hashed from its tile; burned ("/rb<v>") within a fire
## spot's radius of the town (_burn_spots), a ragged edge hashed per building.
func _ruin_sprite(tw: Town, job: Dictionary, name: String, l: Vector2i, sz: Vector2i) -> Dictionary:
	var h := Px.hash3(l.x, l.y, tw.sid * 7 + 5)
	var c := Vector2(l) + Vector2(sz) * 0.5
	for f: Array in job.burn:
		if c.distance_squared_to(f[0]) <= float(f[1]) + float(h % 7):
			var sb := _sp(tw, name + "/rb%d" % ((h >> 5) % _count("RUIN_BURNT")))
			if not sb.is_empty():
				return sb
			break
	var sr := _sp(tw, name + "/r%d" % ((h >> 9) % _count("RUIN_SHAPES")))
	if sr.is_empty():
		sr = _sp(tw, name + "/r0")
	if sr.is_empty():
		sr = _sp(tw, name + "/r")
	return sr

func _prop(tw: Town, job: Dictionary, p: Array) -> void:
	var sp: Dictionary = tw.art.sprites.get("prop/" + String(p[0]), {})
	if sp.is_empty():
		return
	var l := _local(tw, int(p[1]), int(p[2]))
	var foot := Vector2((l.x + 0.5) * TPX, (l.y + 1) * TPX)
	var dst := _sprite(job, l.y, sp, foot)
	_lights_of(tw, job, sp, dst, Vector2.INF)

## A fallen town's prop: stone things (well, totem) still stand, unlit; what burned or rotted (fire pit,
## crates, hay, banner) is a rubble heap or gone.
func _prop_ruin(tw: Town, job: Dictionary, p: Array) -> void:
	var kind := String(p[0])
	var l := _local(tw, int(p[1]), int(p[2]))
	var name := "prop/" + kind
	if kind != "well" and kind != "totem":
		if Px.hash3(l.x, l.y, tw.sid * 7 + 2) % 3 == 0:
			return
		name = "prop/rubble"
	var sp := _sp(tw, name)
	if not sp.is_empty():
		_sprite(job, l.y, sp, Vector2((l.x + 0.5) * TPX, (l.y + 1) * TPX))

## A fallen town's wall tile: the ring is broken in runs of 3 tiles along the wall (hashed): a run still
## stands (a tile in four broken), stands broken (a tile in four a rubble heap), lies in rubble, or is gone.
func _wall_ruin(tw: Town, job: Dictionary, w: Array, wk: int) -> void:
	var l := _local(tw, int(w[0]), int(w[1]))
	var part := String(w[2])
	var base := "wall/%d/" % wk
	var run := Px.hash3(floori(l.x / 3.0) if part == "h" else l.x, floori(l.y / 3.0) if part == "v" else l.y, tw.sid * 7 + 1) % 8
	var one := Px.hash3(l.x, l.y, tw.sid * 7 + 3) % 4 == 0
	var name := ""
	if part == "post":
		name = "post" if run >= 6 else ("postr" if run < 5 else "rubble")
	elif run < 3:
		name = "rubble" if one else part + "r"
	elif run < 5:
		name = "rubble"
	elif run == 5:
		return
	else:
		name = part + "r" if one else part
	var sp := _sp(tw, base + name)
	if sp.is_empty():
		sp = tw.art.sprites.get(base + part, {}) if name != "rubble" else {}
		if sp.is_empty():
			return
	# a post over a run going south sorts just after that run's first tile (as _wall does)
	var below: bool = part == "post" and (job.walls as Dictionary).has(l + Vector2i(0, 1))
	_sprite(job, l.y + (1 if below else 0), sp, Vector2((l.x + 0.5) * TPX, (l.y + 1) * TPX), 1 if below else 0)

## Lane war-l4: a wall tile hurt in a fight: half gone it stands broken, broken it is a heap one can walk over.
func _wall_hurt(tw: Town, job: Dictionary, w: Array, wk: int) -> void:
	var part := String(w[2])
	var gone: bool = int(job.down[Defs.tkey(int(w[0]), int(w[1]))]) == DOWN
	var sp := _sp(tw, "wall/%d/%s" % [wk, "rubble" if gone else part + "r"])
	if sp.is_empty():
		if not gone:
			_wall(tw, job, w, wk)
		return
	var l := _local(tw, int(w[0]), int(w[1]))
	var below: bool = part == "post" and not gone and (job.walls as Dictionary).has(l + Vector2i(0, 1))   # (as in _wall_ruin)
	_sprite(job, l.y + (1 if below else 0), sp, Vector2((l.x + 0.5) * TPX, (l.y + 1) * TPX), 1 if below else 0)

## Ruins: grass takes back a street tile in patches (2x2 blocks, about one in three).
func _overgrown(tw: Town, t: Vector2i) -> bool:
	return Px.hash3(floori(t.x / 2.0), floori(t.y / 2.0), tw.sid * 7 + 4) % 3 == 0

## Night glow of one placed sprite: lit glass (emissive redraw + halo), a pool at the door when it has
## windows, flickering pools at its fires; smoke sources.
func _lights_of(tw: Town, job: Dictionary, sp: Dictionary, dst: Rect2, door: Vector2) -> void:
	var rect: Rect2i = sp.rect
	var col := _light_col(tw.style)
	var wins: Array = sp.get("windows", [])
	for w: Rect2i in wins:
		var wd := Rect2(dst.position + Vector2(w.position), Vector2(w.size))
		job.emis.append([Rect2(Vector2(rect.position + w.position), Vector2(w.size)), wd, EMIS])
		var hr := maxf(w.size.x, w.size.y) * 0.5 + 7.0
		job.lit.append([Rect2(0, 0, 1, 1), Rect2(wd.get_center() - Vector2(hr, hr), Vector2(hr, hr) * 2.0), Color(col.r, col.g, col.b, 0.5)])
	if not wins.is_empty() and door != Vector2.INF:
		var pr := 2.6 * TPX
		job.lit.append([Rect2(0, 0, 1, 1), Rect2(door + Vector2(0, 4) - Vector2(pr, pr), Vector2(pr, pr) * 2.0), Color(col.r, col.g, col.b, 0.55)])
	var lts: Array = sp.get("lights", [])
	var fa := minf(1.0, FIRE_SUM / float(maxi(lts.size(), 1)))
	for lp: Vector2i in lts:
		var c := dst.position + Vector2(lp)
		var fr := 4.0 * TPX
		job.fire.append([Rect2(0, 0, 1, 1), Rect2(c - Vector2(fr, fr), Vector2(fr, fr) * 2.0), Color(col.r, col.g, col.b, fa)])
		# the fire's own pixels glow too
		var fe := Rect2i(lp - Vector2i(5, 7), Vector2i(10, 9)).intersection(Rect2i(Vector2i.ZERO, rect.size))
		if fe.has_area():
			job.emis.append([Rect2(Vector2(rect.position + fe.position), Vector2(fe.size)), Rect2(dst.position + Vector2(fe.position), Vector2(fe.size)), EMIS])
	var smoke: PackedVector2Array = job.smoke
	for s: Vector2i in sp.get("smoke", []):
		if smoke.size() >= SMOKE_MAX:
			break
		var p := dst.position + Vector2(s)
		smoke.append(p)
		job.sph.append(float(Px.hash3(int(p.x), int(p.y), tw.sid) & 0xffff) / 65535.0)
		_grow_box(job, Rect2(p - Vector2(8, 40), Vector2(24, 44)))

func _light_col(style: int) -> Color:
	var st: Dictionary = CD.STYLES[clampi(style, 0, CD.STYLES.size() - 1)]
	if st.species == "alien":
		var c := Color.hex((int(st.map) << 8) | 0xff)
		return c.lerp(Color(1, 1, 1, 1), 0.25)
	return P.GLOW

## Route from a building's door to the plaza along the roads (straight when no road reaches it).
func _route_door(_tw: Town, job: Dictionary, door: Array) -> void:
	var foot: Vector2 = door[0]
	var dt: Vector2i = door[1]
	var start = _road_near(job, [dt, dt + Vector2i(0, 1), dt + Vector2i(-1, 0), dt + Vector2i(1, 0), dt + Vector2i(-1, 1),
		dt + Vector2i(1, 1), dt + Vector2i(0, 2), dt + Vector2i(-1, -1), dt + Vector2i(1, -1)])
	var pts := PackedVector2Array()
	pts.append(foot + Vector2(0, 3))
	_path_to_plaza(job, start, pts)
	_add_route(job, pts, true, 2.5)

## Route from a field to the plaza: walkers tend the field a while, then go back.
func _route_field(tw: Town, job: Dictionary, f: Array) -> void:
	var l := _local(tw, int(f[0]), int(f[1]))
	var ring: Array = []
	for xx in range(-1, CD.FIELD_SIZE.x + 1):
		ring.append(Vector2i(l.x + xx, l.y - 1))
		ring.append(Vector2i(l.x + xx, l.y + CD.FIELD_SIZE.y))
	for yy in CD.FIELD_SIZE.y:
		ring.append(Vector2i(l.x - 1, l.y + yy))
		ring.append(Vector2i(l.x + CD.FIELD_SIZE.x, l.y + yy))
	var start = _road_near(job, ring)
	var h := Px.hash3(l.x, l.y, tw.sid)
	var pts := PackedVector2Array()
	pts.append(Vector2((l.x + 0.5 + (h % 3)) * TPX, (l.y + 0.6 + ((h >> 3) % 2)) * TPX))
	_path_to_plaza(job, start, pts)
	_add_route(job, pts, false, 6.0)

func _road_near(job: Dictionary, cands: Array):
	var par: Dictionary = job.par
	for c: Vector2i in cands:
		if par.has(c):
			return c
	return null

func _path_to_plaza(job: Dictionary, start, pts: PackedVector2Array) -> void:
	var par: Dictionary = job.par
	if start == null:
		var pz: Array = job.lay.get("plaza", [])
		if pz.size() >= 4:
			var l: Vector2i = job.q[0] if not job.q.is_empty() else Vector2i.ZERO
			pts.append(Vector2((l.x + 1.5) * TPX, (l.y + 1.5) * TPX))
		else:
			pts.append(Vector2(TPX * 0.5, TPX * 1.2))
		return
	var c: Vector2i = start
	var guard := 0
	while guard < 400:
		guard += 1
		var p := Vector2((c.x + 0.5) * TPX, (c.y + 0.6) * TPX)
		var n := pts.size()
		# keep turns only: drop the middle of three collinear points
		if n >= 2 and _collinear(pts[n - 2], pts[n - 1], p):
			pts[n - 1] = p
		else:
			pts.append(p)
		var nx: Vector2i = par[c]
		if nx == c:
			break
		c = nx

static func _collinear(a: Vector2, b: Vector2, c: Vector2) -> bool:
	return (absf(a.x - b.x) < 0.01 and absf(b.x - c.x) < 0.01) or (absf(a.y - b.y) < 0.01 and absf(b.y - c.y) < 0.01)

func _add_route(job: Dictionary, pts: PackedVector2Array, hide_start: bool, dwell_end: float) -> void:
	if pts.size() < 2:
		return
	var cum := PackedFloat32Array()
	cum.resize(pts.size())
	var acc := 0.0
	for k in range(1, pts.size()):
		acc += pts[k].distance_to(pts[k - 1])
		cum[k] = acc
	if acc < 8.0:
		return
	job.routes.append([pts, cum, hide_start, dwell_end])

# --- Install / release nodes ----------------------------------------------------------------------------

func _take_batch(tex: Texture2D, tex2: Texture2D = null) -> Batch:
	var b: Batch = _pool_batches.pop_back() if not _pool_batches.is_empty() else null
	if b == null:
		b = Batch.new()
	b.tex = tex
	b.tex2 = tex2
	b.visible = true
	return b

## Swap a finished job's draws into the settlement's nodes (created / taken from the pools on first use).
func _install(tw: Town) -> void:
	var job: Dictionary = tw.job
	tw.job = null
	var tex: Texture2D = tw.art.tex
	var tex2: Texture2D = tw.dart.get("tex") if int(job.dk) >= 0 else null   # lane ruins: the derelict atlas
	_clear_nodes(tw)
	if tw.ground == null:
		tw.ground = _pool_ground.pop_back() if not _pool_ground.is_empty() else null
		if tw.ground == null:
			tw.ground = Batch.new()
			add_child(tw.ground)
	tw.ground.tex = tex
	tw.ground.tex2 = tex2
	tw.ground.visible = true
	tw.ground.items = job.ground
	tw.ground.queue_redraw()
	if tw.rows == null:
		var pr: Array = _pool_rows.pop_back() if not _pool_rows.is_empty() else []
		if pr.is_empty():
			tw.rows = Node2D.new()
			tw.rows.y_sort_enabled = true
			ysort.add_child(tw.rows)
			tw.smoke = Smoke.new()
			tw.smoke.z_index = 1
			tw.rows.add_child(tw.smoke)
		else:
			tw.rows = pr[0]
			tw.smoke = pr[1]
	tw.rows.visible = true
	for fy: int in job.rows:
		var b := _take_batch(tex, tex2)
		b.position = Vector2(0, fy)
		b.items = job.rows[fy]
		tw.rows.add_child(b)
		b.queue_redraw()
	tw.smoke.pts = job.smoke
	tw.smoke.ph = job.sph
	var st: Dictionary = CD.STYLES[clampi(tw.style, 0, CD.STYLES.size() - 1)]
	if st.species == "alien":
		var ac := Color.hex((int(st.map) << 8) | 0xff)
		tw.smoke.col = Color(0.86, 0.84, 0.84).lerp(ac, 0.3)
		tw.smoke.shade = tw.smoke.col.darkened(0.3)
	else:
		tw.smoke.col = Color(0.88, 0.86, 0.84)
		tw.smoke.shade = Color(0.62, 0.62, 0.66)
	tw.smoke.queue_redraw()
	if tw.glow == null:
		var pg: Array = _pool_glow.pop_back() if not _pool_glow.is_empty() else []
		if pg.is_empty():
			tw.glow = Node2D.new()
			_glow_root.add_child(tw.glow)
			tw.lit = Batch.new()
			tw.lit.material = _mat_lit
			tw.lit.clip = false
			tw.glow.add_child(tw.lit)
			tw.fire = Batch.new()
			tw.fire.material = _mat_fire
			tw.fire.clip = false
			tw.glow.add_child(tw.fire)
			tw.emis = Batch.new()
			tw.emis.material = _mat_emis
			tw.glow.add_child(tw.emis)
		else:
			tw.glow = pg[0]
			tw.emis = pg[1]
			tw.lit = pg[2]
			tw.fire = pg[3]
	tw.glow.visible = true
	tw.emis.tex = tw.art.get("gtex", tex)   # the glass / flame mask: frames and walls stay dark
	tw.emis.items = job.emis
	tw.lit.tex = _white
	tw.lit.items = job.lit
	tw.fire.tex = _white
	tw.fire.items = job.fire
	for b2: Batch in [tw.emis, tw.lit, tw.fire]:
		b2.queue_redraw()
	tw.box = (job.box as Rect2).grow(8.0)
	tw.count = int(job.count) + job.emis.size() + job.lit.size() + job.fire.size()
	var lay: Dictionary = job.lay
	tw.nb = 0 if bool(lay.get("ruins", false)) else mini(int(lay.get("occupied", lay.buildings.size())), lay.buildings.size())
	tw.routes = job.routes
	if tw.people.is_empty():
		for k in 6:
			var ps: Dictionary = tw.art.sprites.get("person/%d/%d" % [k / 2, k % 2], {})
			if ps.is_empty():
				tw.people.append([Rect2(), Vector2.ZERO, Vector2.ZERO])
				continue
			var pr: Rect2i = ps.rect
			var po: Vector2i = ps.origin
			tw.people.append([Rect2(pr), Vector2(-po.x, -po.y), Vector2(-(pr.size.x - po.x), -po.y)])
	for w: Walker in tw.walkers:
		w.bind(tw.routes)
	if tw.routes.is_empty():
		for w: Walker in tw.walkers:
			_free_walker(w)
		tw.walkers.clear()
	_place(tw)

func _clear_nodes(tw: Town) -> void:
	tw.count = 0
	if tw.ground != null:
		tw.ground.items = []
		tw.ground.queue_redraw()
	if tw.rows != null:
		for c in tw.rows.get_children():
			if c is Batch:
				(c as Batch).items = []
				(c as Batch).tex2 = null
				tw.rows.remove_child(c)
				_pool_batches.append(c)
	if tw.glow != null:
		for b: Batch in [tw.emis, tw.lit, tw.fire]:
			b.items = []
			b.queue_redraw()

## Pooled batches are out of the tree: free them with the layer.
func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE:
		for b in _pool_batches:
			if is_instance_valid(b):
				b.free()
		_pool_batches.clear()
		for w: Walker in _walkers:
			w.town = null                # walker <-> town references form a cycle: break it
			if w.spr != null and is_instance_valid(w.spr) and w.spr.get_parent() == null:
				w.spr.free()
		for tw: Town in _order:
			tw.walkers.clear()

# --- Culling, glow ----------------------------------------------------------------------------------------

func _cull() -> void:
	settlements_drawn = 0
	items_drawn = 0
	for tw: Town in _order:
		if tw.count > 0:
			settlements_drawn += 1
			items_drawn += tw.count
		var on := false
		if tw.state == S_LIVE or tw.ground != null:
			var a := _anchor(tw)
			on = _view.intersects(Rect2(a + tw.box.position, tw.box.size))
		tw.on = on
		if tw.ground != null:
			tw.ground.visible = on
		if tw.rows != null:
			tw.rows.visible = on
		if tw.glow != null:   # lane world-fog: no window glow over the fog (the glow layer draws above it)
			tw.glow.visible = on and not (main != null and main.has_method(&"fog_hides_tile") and main.fog_hides_tile(Vector2i(tw.sx, tw.sy)))

func _update_glow() -> void:
	var s := smoothstep(0.05, 0.5, darkness)
	var show := s > 0.005 and is_visible_in_tree()
	if _glow_layer.visible != show:
		_glow_layer.visible = show
	if not show:
		return
	if absf(s - _glow_s) > 0.002:
		_glow_s = s
		_mat_emis.set_shader_parameter("strength", s)
		_mat_lit.set_shader_parameter("strength", s)
		_mat_fire.set_shader_parameter("strength", s)
	if zoom != _zoom_seen:
		_zoom_seen = zoom
		_glow_root.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST if zoom >= 1.0 else CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS

# --- A fight in the town (lane war-l4) ---------------------------------------------------------------------

## What is broken in a town: tile key (a house: its top left tile) -> HURT / DOWN.
func _broken(sid: int) -> Dictionary:
	var out := {}
	var tf = sim.get("town_fight")
	if tf == null or not tf.solid.dmg.has(sid):
		return out
	var d: Dictionary = tf.solid.dmg[sid]
	for k: int in d:
		if int(d[k][0]) >= int(d[k][1]):
			out[k] = DOWN
		elif int(d[k][0]) * 2 >= int(d[k][1]):
			out[k] = HURT
	return out

## The same as one number (0 = nothing broken); the order of the keys does not matter.
static func _hurt_key(down: Dictionary) -> int:
	var h := 0
	for k: int in down:
		h += Px.hash3(k, int(down[k]), 4243) + 1
	return h

## Per frame, next to nothing while no town in range is fought over. Every REFRESH_S: who is indoors, a new build when
## something broke or was built up again, the health bars, the line over the plaza of the nearest fight. Reads the sim only.
func _update_fight(delta: float) -> void:
	var tf = sim.get("town_fight")
	if tf == null or (not _fights and tf.rows.is_empty() and tf.solid.dmg.is_empty()):
		return
	_fight_t += delta
	if _fight_t >= REFRESH_S:
		_fight_t = 0.0
		_fights = false
		_fight_tw = null
		for tw: Town in _order:
			tw.fight = tf.fighting(tw.sid)
			if tw.fight and _fight_tw == null:
				_fight_tw = tw
			if tw.fight or tw.hurt != 0 or tf.solid.dmg.has(tw.sid):
				_fights = true
				if tw.state != S_LIVE or tw.art.is_empty():
					continue
				var lay: Dictionary = sim.civs.layout(tw.sid)
				if lay.is_empty() or bool(lay.get("ruins", false)):
					continue
				if tw.fight and tw.dkey < 0:       # the broken art is ready before the first wall falls
					_request_dart(tw.style, int(lay.tech))
				if tw.job == null and tw.hurt != _hurt_key(_broken(tw.sid)):
					tw.key = int(lay.key)
					tw.job = _new_job(tw, lay)
					rebuilds += 1
		_fight_signs(tf)
	if _fight_tw != null:
		var a := _anchor(_fight_tw)
		_bars.position = a
		if _fight_label.text != "":
			var m := GameTheme.px(2)
			var view := get_viewport().get_visible_rect().size
			var at := get_global_transform_with_canvas() * (a + _fight_px)
			var on := Rect2(Vector2.ZERO, view).has_point(at) and is_visible_in_tree()
			if on != _fight_layer.visible:
				_fight_layer.visible = on
			if on:
				var sz := _fight_box.size
				_fight_box.position = Vector2(clampf(at.x - sz.x * 0.5, m, maxf(m, view.x - sz.x - m)),
					clampf(at.y - sz.y, m, maxf(m, view.y - sz.y - m))).round()

## The bars and the words of the nearest fight ("" and none when there is none).
func _fight_signs(tf) -> void:
	if _bars == null or not is_instance_valid(_bars):
		_bars = Bars.new()
		_bars.z_index = 1
		ysort.add_child(_bars)
	var line := ""
	var items: Array = []
	if _fight_tw != null:
		var tw := _fight_tw
		var lay: Dictionary = sim.civs.layout(tw.sid)
		var z: Array = lay.plaza
		var l := _local(tw, int(z[0]), int(z[1]))
		_fight_px = Vector2((l.x + float(z[2]) * 0.5) * TPX, (l.y - 1) * TPX)
		if not (main != null and main.has_method(&"fog_hides_tile") and main.fog_hides_tile(Vector2i(int(z[0]), int(z[1])))):
			line = _fight_line(tf, tw.sid)
			items = _fight_bars(tf, tw, lay)
	if items != _bars.items:
		_bars.items = items
		_bars.queue_redraw()
	if line != _fight_label.text:
		_fight_label.text = line
		_fight_box.reset_size()
	if line == "" and _fight_layer.visible:
		_fight_layer.visible = false

## The line over the plaza for me: how long till the town falls, or what to do when nobody defends it any more.
func _fight_line(tf, sid: int) -> String:
	var r: Dictionary = tf.rows[sid]
	if int(r.won) != 0 or sim.diplo == null or sim.civs.held.has(sid):   # (war-l6: a rising is not about the plaza)
		return ""
	var mine: bool = sim.diplo.war(AD.player_faction(me), AD.Faction.CIV_FIRST + int(r.civ))
	var left: int = tf.seconds_left(sid)
	if left >= 0:
		if mine and MeView.is_mp(sim):
			mine = tf.holder(sim, sid) == me
		return ("Ours in %d s" if mine else "Falls in %d s") % left
	return "Hold this plaza to take the town" if mine and int(r.men) == 0 else ""

func _fight_bars(tf, tw: Town, lay: Dictionary) -> Array:
	var out: Array = []
	if not tf.solid.dmg.has(tw.sid) or not tf.solid.boxes.has(tw.sid):
		return out
	var d: Dictionary = tf.solid.dmg[tw.sid]
	var house: Dictionary = tf.solid.boxes[tw.sid].house
	for k: int in d:
		var left := 1.0 - float(d[k][0]) / float(maxi(int(d[k][1]), 1))
		if left <= 0.0:
			continue
		var at := Defs.key_tile(k)
		var l := _local(tw, at.x, at.y)
		var wide := 1
		var top := float(l.y * TPX)
		if house.has(k):
			var role := String(lay.buildings[int(house[k])][0])
			var sz: Vector2i = CD.ROLE_SIZE.get(role, Vector2i(2, 2))
			var sp: Dictionary = tw.art.sprites.get("%s/%d" % [role, int(lay.tech)], {}) if tw.art != null else {}
			wide = sz.x
			if not sp.is_empty():          # just over its roof (a house is lower than the ground it stands on is deep)
				top = (l.y + sz.y) * TPX - float(sp.origin.y)
		out.append([(l.x + wide * 0.5) * TPX, top - 6.0, 8.0 * wide, left])
	return out

## What the line over the plaza says now ("" when hidden). Tests / tools.
func fight_text() -> String:
	return _fight_label.text if _fight_layer != null and _fight_layer.visible else ""

# --- Hover line -------------------------------------------------------------------------------------------

## Per frame: hit-test the sites in range when the mouse changes tile (or every REFRESH_S: towns move in
## and out, the camera wraps), re-ask the line at most every REFRESH_S, follow the cursor.
func _update_hover(delta: float) -> void:
	_hover_t += delta
	var vp := get_viewport()
	var scr := Vector2.ZERO          # screen px (the note) and layer-local px (the hit-test)
	var mp := mouse_local
	if mouse_local != Vector2.INF:
		scr = get_global_transform_with_canvas() * mouse_local
	else:
		scr = main.mouse_override if main != null and main.mouse_override != null else vp.get_mouse_position()
		mp = get_global_transform_with_canvas().affine_inverse() * scr
	var tile := Vector2i(floori((mp.x + origin_x) / TPX), floori((mp.y + origin_y) / TPX))
	var due := _hover_t >= REFRESH_S
	if tile != _hover_tile or due:
		_hover_tile = tile
		var sid := -1
		var fogged: bool = main != null and main.has_method(&"fog_hides_tile") and main.fog_hides_tile(tile)   # lane world-fog
		if not fogged and (mouse_local != Vector2.INF or vp.get_visible_rect().has_point(scr)):   # the real mouse: inside the window
			for tw: Town in _order:
				var dx := tile.x - tw.ux
				var dy := tile.y - tw.sy
				if dx * dx + dy * dy <= tw.r * tw.r:
					sid = tw.sid
					break
		if sid != _hover_sid or (sid >= 0 and due):
			_hover_sid = sid
			_hover_t = 0.0
			var line := ""
			if sid >= 0:
				line = Contract.hide_unmet(sim, String(sim.civs.settlement(sid).get("line", "")))
				if sim.held_towns != null and sim.held_towns.holder(sid) >= 0:   # war-l6
					line += "\nYour town. Click a house to see more." if sim.held_towns.holder(sid) == me else "\n%s holds this town." % sim.held_towns._player(sim, sim.held_towns.holder(sid))
			if line != _hover_label.text:
				_hover_label.text = line
				_hover_box.reset_size()
				_hover_at = Vector2.INF
	var show := _hover_sid >= 0 and _hover_label.text != ""
	if _hover_layer.visible != show:
		_hover_layer.visible = show
	if show and scr != _hover_at:
		_hover_at = scr
		_hover_box.position = _hover_pos(scr, _hover_box.size, vp.get_visible_rect().size)

## Above-right of the cursor (the HUD's placement tip sits below-right), below it near the top, on screen.
static func _hover_pos(at: Vector2, sz: Vector2, view: Vector2) -> Vector2:
	var m := GameTheme.px(2)
	var p := at + Vector2(GameTheme.px(9), -sz.y - GameTheme.px(5))
	if p.y < m:
		p.y = at.y + GameTheme.px(12)
	p.x = clampf(p.x, m, maxf(m, view.x - sz.x - m))
	p.y = clampf(p.y, m, maxf(m, view.y - sz.y - m))
	return p.round()

## The line shown now ("" when hidden). Tests / tools.
func hover_text() -> String:
	return _hover_label.text if hover_shown() else ""

func hover_shown() -> bool:
	return _hover_layer != null and _hover_layer.visible and _hover_sid >= 0

# --- People -------------------------------------------------------------------------------------------------

## Walker quotas: nearest settlements first, PEOPLE_PER_BUILDING_PCT of their buildings, CD.PEOPLE_MAX_VIEW in all.
func _assign_people() -> void:
	if _walkers.is_empty():
		return
	var left := CD.PEOPLE_MAX_VIEW
	for tw: Town in _order:
		var q := 0
		if tw.state == S_LIVE and not tw.routes.is_empty():
			q = mini(maxi(2, (tw.nb * CD.PEOPLE_PER_BUILDING_PCT + 99) / 100), left)
		tw.quota = q
		left -= q
		while tw.walkers.size() > q:
			_free_walker(tw.walkers.pop_back())
	for tw: Town in _order:
		while tw.walkers.size() < tw.quota and not _free_walkers.is_empty():
			var w: Walker = _free_walkers.pop_back()
			var slot := tw.walkers.size()
			var h := Px.hash3(tw.sid, slot, 4111)
			w.town = tw
			w.route = h % tw.routes.size()
			w.phase = float(h % 997) / 10.0
			w.speed = WALK_SPEED * (0.8 + float((h >> 10) % 40) / 100.0)
			w.v = (h >> 6) % 3
			w.off = Vector2(float((h >> 12) % 7) - 3.0, float((h >> 15) % 5) - 2.0)
			w.slot = slot
			w.run = 0.0 if tw.fight else -1.0      # first seen in a fight: they are indoors
			w.frame = -1
			w.pos = Vector2.INF
			w.bind(tw.routes)
			if w.spr == null:
				w.spr = Sprite2D.new()
				w.spr.centered = false
				w.spr.region_enabled = true
				ysort.add_child(w.spr)
			elif w.spr.get_parent() == null:
				ysort.add_child(w.spr)
			w.spr.texture = tw.art.tex
			w.spr.visible = false
			tw.walkers.append(w)

func _free_walker(w: Walker) -> void:
	w.town = null
	if w.spr != null:
		w.spr.visible = false
	_free_walkers.append(w)

func _update_walkers() -> void:
	people_active = 0
	var ran := RUN_SPEED * maxf(_vt - _walk_vt, 0.0)
	_walk_vt = _vt
	var show := zoom >= PEOPLE_MIN_ZOOM
	for tw: Town in _order:
		if tw.walkers.is_empty():
			continue
		if not show or not tw.on or tw.routes.is_empty():
			for w: Walker in tw.walkers:
				if w.spr.visible:
					w.spr.visible = false
			continue
		var a := _anchor(tw)
		var people: Array = tw.people
		for w: Walker in tw.walkers:
			var n := w.n
			if n < 2:
				continue
			var u := fposmod(_vt + w.phase, w.period)
			var s := 0.0
			var dir := 0
			var walk := w.walk
			if tw.fight:                       # lane war-l4: they run home and stay there
				if w.run < 0.0:
					w.run = w.way(u)
				w.run = maxf(w.run - ran, 0.0)
				s = w.run
				dir = -1
				if s <= 0.0:
					if w.spr.visible:
						w.spr.visible = false
					continue
			elif w.run >= 0.0:                 # over: out again, not all at once
				w.run = -1.0
				w.phase = -_vt + WALK_DWELL0 * float(w.slot % 8) / 8.0
				continue
			elif u < WALK_DWELL0:
				if w.hide:
					if w.spr.visible:
						w.spr.visible = false      # indoors
					continue
			elif u < WALK_DWELL0 + walk:
				s = (u - WALK_DWELL0) * w.speed
				dir = 1
			elif u < WALK_DWELL0 + walk + w.dw1:
				s = walk * w.speed
			else:
				s = (w.period - u) * w.speed
				dir = -1
			var cum := w.cum
			var g := clampi(w.seg, 0, n - 2)
			while g < n - 2 and cum[g + 1] < s:
				g += 1
			while g > 0 and cum[g] > s:
				g -= 1
			w.seg = g
			var p0 := w.pts[g]
			var p1 := w.pts[g + 1]
			var p := p0.lerp(p1, clampf((s - cum[g]) / maxf(cum[g + 1] - cum[g], 0.001), 0.0, 1.0))
			var flip := w.flip
			if dir != 0:
				var dx := (p1.x - p0.x) * dir
				if absf(dx) > 0.5:
					flip = dx < 0.0
			var frame := (int(_vt * 6.0 + w.phase) & 1) if dir != 0 else 0
			if frame != w.frame or flip != w.flip or not w.spr.visible:
				var pf: Array = people[w.v * 2 + frame]
				w.spr.region_rect = pf[0]
				w.spr.flip_h = flip
				w.spr.offset = pf[2] if flip else pf[1]
				w.frame = frame
				w.flip = flip
				w.spr.visible = true
			var np := (a + p + w.off).round()
			if np != w.pos:
				w.pos = np
				w.spr.position = np
			people_active += 1
