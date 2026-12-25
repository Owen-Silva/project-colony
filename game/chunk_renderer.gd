extends Node2D
## Streams chunk terrain sprites in/out around the camera. Visual only: reads the sim's World,
## never writes game state. Each chunk = one Sprite2D whose texture is a 34x34 R8 terrain-id map
## (the chunk's 32x32 tiles + a 1-tile apron copied from the 8 neighbour chunks, wrapping E-W), drawn
## by game/art/terrain.gdshader (autotiled transitions, water, cliffs). The sprite's region is the
## inner 32x32, so every pixel sees its real neighbours: borders are seamless across chunks and across
## the east-west wrap (the shader's noise period divides the world width in px).
## Each pooled sprite has its own ShaderMaterial (same shader + textures) only for `origin_tiles`,
## the world tile of the id map's top-left (noise/material continuity); one draw per chunk either way.
## The object layer (game/object_layer.gd: trees, bushes, rocks, crops...) is streamed with the same keys.
##
## Chunk keys are UNWRAPPED (ucx can be < 0 or >= WORLD_WIDTH_CHUNKS); the data comes from the
## wrapped chunk. Positions are relative to a floating origin (origin_x/origin_y, in px, float64)
## so float32 node positions stay precise however far the hero walks.
## Biomes (BIOMES_CONTRACT.md section 7): a gen 2 planet's own biomes are baked at landing (biome_bake.gd)
## and the id map holds material ids (terrain id + the tile's biome slot); gen 1 maps are unchanged terrain ids.

const Defs = preload("res://sim/defs.gd")
const Art = preload("res://game/art/art.gd")
const TM = preload("res://game/art/terrain_material.gd")
const Bake = preload("res://game/art/biome_bake.gd")
const Ambient = preload("res://game/art/ambient.gd")
const IndustryDraw = preload("res://game/art/industry_draw.gd")
const P = preload("res://game/art/palette.gd")
const Px = preload("res://game/art/px.gd")
const MeView = preload("res://game/me_view.gd")
const Explore = preload("res://sim/explore.gd")
const LandingCover = preload("res://game/landing_cover.gd")   # lane bio-flash
const MapView = preload("res://game/map_view.gd")             # lane join-hitch: the map's colours, measured under the cover
const CHUNK_PX := Defs.CHUNK_SIZE * Defs.TILE_PX
const MAP := Defs.CHUNK_SIZE + 2        # id map side incl. the apron

var world                      # sim World (read-only use)
var objects                    # game/object_layer.gd or null (streamed with the terrain)
var budget_usec := 2000        # per-frame build budget; at least one chunk per frame when needed
var origin_x := 0.0
var origin_y := 0.0
var zoom := 2.0

var _base: ShaderMaterial      # template material (shared textures/tables)
var planet = null              # biome_bake Planet the materials were made for
# Landing re-bake (lane bio-view-4): a gen 2 planet's biomes bake on WorkerThreadPool (Bake.begin); the view keeps
# drawing the art it has (today's gen 1 look on a first world) and update_view swaps every material, the chunk
# refill and the object layer in ONE frame once the workers are done. Gen 1 never bakes (same frame as before).
var async_bake := true         # false: bake on the main thread inside setup() (tests' before/after, bench)
var _bake = null               # Planet still baking on the workers; null when none
var _bake_t0 := 0              # usec the landing started (setup)
var _land_ms := 0.0            # the landing call's own main-thread time (plan + task launch)
var landing_bake_ms := 0.0     # main-thread ms of the last planet switch: landing call + swap frame (bench)
var landing_swap_ms := 0.0     # the swap frame alone: install bake + material table + every chunk material + objects
var landing_wait_ms := 0.0     # landing -> swap wall time (lane bio-flash: under the landing cover, never seen)
var cover = null               # lane bio-flash: game/landing_cover.gd while a landing bake is pending (+ its fade)
const HOLD_USEC := 8000        # build budget per frame while the cover waits for the screen (at least; see update_view)
const HOLD_USEC_MAX := 33000    # ... and at most, however long the last frame was
const HOLD_MS := 4000          # ... and it waits no longer than this
var _whole := false             # the next update_view makes every square on the screen (at_once)
var _hold_t0 := 0              # ticks msec since when the cover waits for the screen to be complete (0: it does not)
var _view_t := 0               # ticks usec of the last update_view
var _slot_cache := {}          # chunk key -> its one biome's material row, or -1 when mixed (biomes never change)
var _live := {}                # Vector2i(ucx, cy) -> Sprite2D
var _pool: Array = []
var _stale := {}               # live chunks still showing the World setup(.., keep) replaced (see _refill)
var worst_build_ms := 0.0      # gen + encode + upload (+ objects), main thread
var worst_gen_ms := 0.0        # terrain generation only
var built_total := 0
var build_ms_total := 0.0

# Art-resolution terrain (perf lane): at zoom >= OFFSCREEN_ZOOM the terrain shader quantises every screen
# pixel to its art pixel, so at 2x four screen pixels (nine at 3x) computed the same colour. Instead this
# node's canvas item is re-parented (RenderingServer) into _tvp, a SubViewport at 1 texel per art px
# covering the view, and _tview (a Sprite2D right above this node in the world) draws it back through the
# camera with nearest filtering: the same pixels for a quarter of the shader work. Below that zoom the
# chunks draw straight to the screen as before (mip-sampled, no quantising).
const OFFSCREEN_ZOOM := 1.5
var offscreen_on := true       # false: always draw direct (A/B, tests)
var offscreen := false         # currently drawing through _tvp
var _tvp: SubViewport
var _tview: Sprite2D

# Far-view cache (v021-farzoom): below FAR_ZOOM the terrain shader ran once per screen pixel every frame,
# though at those zooms only the water moves (foam near shores, the sway on the deep-shelf edge). Instead this
# node's canvas item is re-parented into _fw, a World2D drawn only by FAR_TILE x FAR_TILE SubViewports that
# each hold one world-aligned square of the view at screen resolution (FarTile; a Sprite2D under _fhold, right
# above this node, puts it back at 1/zoom scale). A tile renders once when it appears or its chunks change
# (build, refill, fog, roads, deposits) and every zoom change drops them all; on-screen tiles whose chunks
# have moving water (_fanim) are re-rendered a few at a time, so each refreshes every far_period() frames
# (>= FAR_REFRESH_FRAMES, ~FAR_MAX_HZ). Panning slides the tiles; FAR_MARGIN screen px of tiles around the
# view are pre-rendered (FAR_PREFETCH per frame). At zoom >= FAR_ZOOM nothing changes.
const FAR_ZOOM := 1.0
const FAR_TILE := 256            # tile side in screen px at 0.5x (128 at 0.25x): half a chunk either way
const FAR_CELL := 8               # motion mask cell side in tiles (4 x 4 cells per chunk)
const FAR_MARGIN := 96.0
const FAR_PREFETCH := 2
const FAR_GLIDE_TILES := 3       # new tiles a frame under a camera glide where the earlier ones still cover the ground
const FAR_LATE_HZ := 180.0      # and a second once the glide has ended: a slow machine catches up in fewer frames
const FAR_LATE_MAX := 9          # (never more than this in one)
const FAR_BACK_MAX := 96         # earlier tiles kept at most, a small one = a quarter (a fast wheel changes the glide's end again and again)
const FAR_LET_GO := 2             # hidden tiles over the pool's limit let go a frame (_far_trim)
const FAR_LAP := 1.0 / 16.0       # px a tile reaches over its right and lower neighbour while the camera scales it (_far_soft)
const FAR_REFRESH_FRAMES := 3
const FAR_MAX_HZ := 15.0
const GROUND_PAD := 16.0         # world px a road join / deposit may draw past its chunk
var farcache_on := true        # false: draw direct below 1x as before (A/B, tests)
var far := false               # currently drawing through the far tiles
var far_renders := 0           # tile renders so far (tests / bench)
var far_drops := 0             # whole-cache drops (zoom changes, far mode off)
var far_period_fixed := 0      # bench only (--bench-farperiod=N): water refresh every N frames, 0 = auto
var far_tile := 0              # bench only (--bench-fartile=N): tile size in screen px, 0 = auto (far_tile_px)
var _fw: World2D
var _fhold: Node2D
var _ftiles := {}              # unwrapped tile key -> FarTile
var _fpool: Array = []
var _tz := 0.5                 # the zoom the far tiles are drawn for: the camera's, or the end of its glide (set_zoom's goal)
var _fback: Array = []         # FarTiles of the zoom before, shown scaled until the new ones cover them
var _fgrid := {}               # ... by place: tile side in world px -> {tile key: how many} (_far_grid)
var _fnew := {}                # chunk key -> 0 its own ground changed, 1 a neighbour's, since _fback stands in: drawn before the rest
var _soft := false             # the tiles are on screen at another zoom than their own (_far_soft)
var _spells := 0               # times the far view came on (the first two: _far_first)
var _first: FarTile            # the smooth one of that frame
var _first_f := -1             # its process frame
var far_fps_fixed := 0.0       # tests only: the frame rate far_late_tiles goes by, 0 = the real one
var _glide_n := -1             # update_views since the glide's last step (-1: no glide)
var _fanim := {}               # chunk key -> its motion mask at far zoom (_chunk_motion; lazy; erased on refill/release)
var _fkind := PackedByteArray()   # id byte -> 0 land, 1 shelf water, 2 deep water (for _fanim)
var _fkind_of: ShaderMaterial

# Background terrain generation (perf lane): World.get_chunk generates on the main thread (2.5-6 ms on the
# laptop, the biggest single frame spike while walking). The renderer pre-generates the chunks it will need
# (the view + PREFETCH chunks around it) one at a time on a WorkerThreadPool task with its OWN WorldGen
# (same seed = same bytes; nothing shared with the sim), then hands the bytes to the World on the main
# thread exactly as World.get_chunk would cache them (diffs re-applied). A chunk the view needs right now
# that isn't ready yet is still generated synchronously, as before.
const PREFETCH := 2
var async_gen := true
var _agen                      # WorldGen owned by the worker task (one task at a time)
var _task := -1
var _task_key := Vector2i.ZERO
var _task_out := PackedByteArray()
var _task_bio := PackedByteArray()   # its biome bytes (generate_chunk2; empty on gen 1)
var _task_stale := false       # the running task was cut for a World setup() has since replaced: dropped when done
var adopted_total := 0

# Ground overlay (lane s3b-chunks): ore deposits and roads, drawn in world px into two retained canvas
# items per chunk (Ground nodes, children of the chunk sprite at scale 1/TILE_PX, so they pool, move and
# hide with it and render through the TerrainBuffer like the terrain). Their draw lists are recorded only
# when a chunk (re)builds and its deposits/roads changed, a deposit is used up, or a building footprint
# covers/uncovers deposit tiles; never per frame (nor on zoom: the road art is mipmapped, not re-drawn).
# Under a building footprint (a mine's own ore pile, a house) and under a road no deposit decal is drawn.
# A mountain's cliff face hangs ~17 px into the tile below it (terrain.gdshader: spread 4 + 12 + wobble):
# decals and road beds there start below it, so the cliff stays in front.
const SPENT_CHECK_FRAMES := 30          # used-up deposits are looked for every N update_view calls
const CLIFF_PX := 17
const ROAD_M := 4                       # paving inset from a tile side with no road neighbour (the shoulder)
const ROAD_STONES := 22                 # flagstones per pattern side (~12 px each, ~2-3 across a road)
const ROAD_R := 6.0                     # radius of a road end's / outer corner's rounding (px)
const ROAD_VAR := 3                     # edge variants per neighbour shape (picked per tile by hash)
const COBBLE_PX := 256                  # paving pattern side (8x8 tiles; divides the world px width: seamless)
# Road neighbour mask bits (_road_items): 1 N, 2 E, 4 S, 8 W, 16 NE, 32 SE, 64 SW, 128 NW.
var colony                     # sim Colony (read-only: deposit_left, roads); main may set it, else found via an ancestor's `sim`
var ground_redraws := 0        # Ground _draw calls (tests, bench)
var _art
var _colony_world = null       # world the colony lookup ran for
var me := 0:                   # MP: whose deposits read as spent (main sets it; never derived here)
	set(v):
		if v != me:
			me = v
			_colony_world = null   # re-pick my colony on the next update_view
var _sim = null                # the sim `colony` was found through (MP: every colony's roads, my colony)
var _pn := 1                   # _sim.players.size() at the last lookup (> 1 = MP)
var _mp_roads := {}            # MP: every colony's roads merged (refilled in place; objects.roads points at it)
var _mp_roads_n := -1          # sum of the colonies' road counts when merged; -1 = stale
var _road_idx := {}            # chunk key -> Array of road tile keys (from colony.roads)
var _road_idx_n := -1          # roads.size() when indexed; -1 = stale
# MP fog: a rival's road tile is merged only once I have explored it (explored land only grows).
var _road_seen := {}           # rival road tiles found explored (sticky; cleared with the explore)
var _road_ex = null            # the explore _road_seen / the fog lists were filled from
var _road_fogc := {}           # explore cell key -> Array of rival road tiles there not explored yet
var _road_fogk := PackedInt64Array()   # keys of _road_fogc (re-checked a slice per update; swap-removed)
var _road_cur := 0             # next _road_fogk index to re-check; 0 = between passes
var _road_ver := -1            # my explore version when the last pass began
var _road_wait := 0            # update_view calls since the last pass ended
var _road_hit := {}            # chunk key -> true: chunks that gained a road this step (reused)
const ROAD_FOG_FRAMES := 15    # a pass over the fogged cells starts at most every N updates, only if explore changed
const ROAD_FOG_SLICE := 64     # fogged cells re-checked per update during a pass
const ROAD_SEEN_MAX := 65536
# MP fog (lane mp-fog): terrain the sim changed on a tile I have NOT explored (a rival's cleared footprint: Colony
# place_checked sets T.DIRT under every building; its felled trees, fields, mined rock: World._diff_by_chunk) draws as
# the generated terrain, here and in the object layer (objects.fog = self), so a hidden rival colony leaves no mark.
# N=1 (or a sim without exploration): _fog_ex stays null and every path below is skipped.
var _fog_ex = null             # MY explore while MP; null = the world's bytes as they are
var _fog_world = null          # world _fog_base was read from
var _fog_cache := {}           # chunk key -> [view bytes (null: nothing hidden), explored bits, edit_ver, hidden cell bits]
var _fog_base := {}            # tile key -> generated terrain (World.base_tile is a noise sample)
var _fog_ver := -1             # my explore version at the last reveal pass
var _fog_wait := 0             # update_view calls since that pass
var _fog_hit := {}             # chunk key -> true: chunks whose hidden tiles came out of fog (reused)
var _fog_all := false          # the cache was dropped: every drawn chunk re-fills on the next update
const TERRAIN_FOG_FRAMES := 15  # a reveal pass at most every N updates, and only when my explore changed
const FOG_CACHE_MAX := 4096
const FOG_BASE_MAX := 65536
var _spent := {}               # deposit ids already seen used up
var _blocked_n := -1           # world.blocked.size() at the last look
var _spent_tick := 0
static var _road_tex: ImageTexture     # paving + edge atlas (_road_image), made at the first road draw; shared
static var _road_img: Image            # built once per run on a worker thread from the first setup()
static var _road_task := -1
static var _road_slot := PackedInt32Array()   # neighbour mask -> edge atlas slot (-1: inside, no edge)
var _dep_tex := {}             # deposit sprite name -> [AtlasTexture, origin, size] (ArtSet lookups cost ~10 us)
var _dep_names: Array = []     # [kind][variant] -> sprite name (IndustryDraw.deposit_sprite's rule)
var ground_draw_usec := 0      # time spent in Ground _draw callbacks (bench)
var road_draw_usec := 0        # the road part of it

## keep (a re-attach after a join: the same world, loaded again): the drawn chunks stay up as they are and are made
## again from the new World a few per frame (update_view, within budget_usec), so nothing blinks and no frame pays for
## all of them. When they were drawn for somebody else (`me` changed) they are dropped instead.
func setup(p_world, keep := false) -> void:
	if world != p_world:
		if keep:
			if world != null and _colony_world == world:
				for k: Vector2i in _live:
					_stale[k] = true
			else:
				clear()
			_fog_all = false                      # every kept chunk is made again anyway
		# Lane v021-drop: never wait here for a running chunk task. It is low priority, so on a busy PC it can sit
		# in the WorkerThreadPool queue behind a just-joined game's warm-up work (biome bake, army/civ art, road
		# paving); waiting for it froze an MP guest's re-attach (the round trip at a join or resync) for 17-45 s and
		# the host heard nothing. The task keeps its own WorldGen; its bytes belong to the old World and are dropped.
		if _task >= 0 and not WorkerThreadPool.is_task_completed(_task):
			_task_stale = true
		else:
			drain_async()
		_agen = null                              # new world (new game / load): new seed
		_slot_cache.clear()
	world = p_world
	_find_colony()
	if _road_tex == null and _road_img == null and _road_task < 0:
		_road_task = WorkerThreadPool.add_task(func(): _road_img = _road_image(), false, "road paving")
	_sync_planet()
	if objects != null:
		objects.setup(world)

## The planet's biomes pick the material table. Gen 1 keeps today's one material (made once, never rebuilt).
## A gen 2 planet bakes its own biomes once (the landing re-bake) on worker threads; update_view swaps every
## chunk material to it in one frame when it is ready (see async_bake).
func _sync_planet() -> void:
	var t0 := Time.get_ticks_usec()
	var p = Bake.begin_for(world, async_bake)   # planet-look: the planet's own palette (zeros at home)
	if p == _bake:
		return                                        # already baking for this set
	_bake = null
	if Bake.ready(p):
		_cover_hold()
		if not _switch(Bake.finish(p)):
			return                                    # same planet (or gen 1 -> gen 1): nothing switched
		landing_swap_ms = (Time.get_ticks_usec() - t0) / 1000.0
		landing_bake_ms = landing_swap_ms
		landing_wait_ms = 0.0
		return
	_bake = p
	_bake_t0 = t0
	if _base == null:                              # first world: today's gen 1 look until the swap (never seen:
		_switch(Bake.plain())                      # the landing cover is over it)
	_cover_up()
	_land_ms = (Time.get_ticks_usec() - t0) / 1000.0

## Lane bio-flash: the landing cover goes up with the bake, in the landing call itself (before any frame is drawn),
## so the plains look the view draws meanwhile (or the previous planet's) is never seen. View only.
func _cover_up() -> void:
	_hold_t0 = 0
	if cover != null and is_instance_valid(cover) and not cover.is_queued_for_deletion():
		cover.up()
		return
	cover = LandingCover.new(self)
	add_child(cover)

## Lane join-hitch: the planet's art is in, but the trees on the screen are still the plains ones (or none): the cover
## stays until every chunk on the screen has its ground and its own objects and the map has the planet's colours
## (_hold_step), then fades.
## A cover that is gone or fading already (its own time cap) is not held: nothing hides the work, so no big budgets.
func _cover_hold() -> void:
	if cover == null:
		return
	if not is_instance_valid(cover) or cover.fading:
		_cover_down()
	else:
		_hold_t0 = maxi(Time.get_ticks_msec(), 1)

## A landing whose planet is baked already (a friend who joins again): cover its bare ground too, until the trees stand.
func cover_landing() -> void:
	if _bake == null and planet != null and not planet.gen1:
		_cover_up()
		_cover_hold()

## A turn to a planet whose looks are here already (main.show_body, after setup): no cover hides its ground coming in, so
## the next update_view makes every square on the screen at once, and the trees get the bigger budget they have under a
## cover, those on the screen first. Land that is not generated yet (a planet just woken) takes longer: the cover then.
func at_once() -> void:
	_whole = _bake == null and cover == null
	_far_drop()                                    # no far tile of the old planet stands in for the new one

## Under the cover the map's colours are measured too: a little while ground and trees come in, then with the whole
## budget. Without them the minimap is orange for some seconds after the picture came up, on a slow machine.
func _hold_step(cx: float, cy: float, half: Vector2, hold: int) -> void:
	if Time.get_ticks_msec() - _hold_t0 < HOLD_MS:
		var done := _screen_ready(cx, cy, half)
		if cover != null:                          # (at_once: none, the map measures its colours at its own pace)
			MapView.refresh_palette(hold if done else HOLD_USEC)
		if not done or (cover != null and MapView.palette_waits()):
			return
	_cover_down()

func _screen_ready(cx: float, cy: float, half: Vector2) -> bool:
	var x1 := floori((cx + half.x) / CHUNK_PX)
	var y1 := mini(floori((cy + half.y) / CHUNK_PX), Defs.WORLD_HEIGHT_CHUNKS - 1)
	for y in range(maxi(floori((cy - half.y) / CHUNK_PX), 0), y1 + 1):
		for x in range(floori((cx - half.x) / CHUNK_PX), x1 + 1):
			if not _live.has(Vector2i(x, y)) or _stale.has(Vector2i(x, y)):
				return false
	return objects == null or objects.ready_in(Rect2(cx - half.x - origin_x, cy - half.y - origin_y, half.x * 2.0, half.y * 2.0))

## The screen is complete (or a tool does not wait for it): the cover fades out over its FADE_S and frees itself.
func _cover_down() -> void:
	_hold_t0 = 0
	if cover != null and is_instance_valid(cover):
		cover.fade()
	cover = null

## A landing bake is still on the worker threads (the view shows the previous art).
func bake_pending() -> bool:
	return _bake != null

## 0..1 of the pending landing bake (the landing cover's bar); -1 with none.
func bake_progress() -> float:
	return Bake.progress(_bake) if _bake != null else -1.0

## Install a landing bake now, waiting for its workers on the main thread (tests, tools).
func drain_bake() -> void:
	if _bake != null:
		_swap_bake()
	_cover_down()

## The swap frame: install the baked planet (shared art set + species), new material table, every chunk
## material and refill, and the object layer's species, all in this one call.
func _swap_bake() -> void:
	var t0 := Time.get_ticks_usec()
	var p = _bake
	_bake = null
	_switch(Bake.finish(p))
	if objects != null:
		objects._sync_planet()
	_cover_hold()
	var t1 := Time.get_ticks_usec()
	landing_swap_ms = (t1 - t0) / 1000.0
	landing_bake_ms = _land_ms + landing_swap_ms
	landing_wait_ms = (t1 - _bake_t0) / 1000.0

## Point the view at planet p: material table + every pooled/live chunk material (refilled). False when p is
## already drawn (or both are gen 1: today's one material stays).
func _switch(p) -> bool:
	if p == planet and _base != null:
		return false
	var was_gen1: bool = planet == null or planet.gen1
	planet = p
	_slot_cache.clear()
	if _base != null and was_gen1 and p.gen1:
		return false
	if p.gen1:
		_base = TM.make(Art.get_set(), _draw_zoom())
	else:
		_base = TM.make(Art.get_set(), _draw_zoom(), p.rows, p.kinds, p.extras)
	for spr: Sprite2D in _pool:
		spr.material = null                        # it gets its own when it is used again (_build)
	for k: Vector2i in _live.keys():
		var spr: Sprite2D = _live[k]
		spr.material = _base.duplicate()
		(spr.material as ShaderMaterial).set_shader_parameter("zoom", _draw_zoom())
		_fill(k, spr)
	return true

## At the start of the game: the shaders of the other planets are ready before he lands on one.
func warm() -> void:
	TM.warm(self, _base)

func clear() -> void:
	for k in _live.keys():
		_release(k)
	_far_drop()                                    # the earlier zoom's tiles would show the world before this one

func loaded_count() -> int:
	return _live.size()

func set_origin(ox: float, oy: float) -> void:
	origin_x = ox
	origin_y = oy
	for k in _live:
		_live[k].position = _chunk_pos(k)
	for ft: FarTile in _fback:
		_far_place(ft)
	for t in _ftiles:
		_far_place(_ftiles[t])                     # same world square: only the local placement moves
	if objects != null:
		objects.set_origin(ox, oy)

## goal: the zoom a camera glide ends at (z is one step of it); below 0 = a jump, which draws every far tile afresh.
## Under a glide the far tiles are drawn once, for its end, and the camera scales them; until they are there the
## earlier ones stay (_far_update). Ending at 1x or more, where no far tile is used, the ones there are simply scale up.
func set_zoom(z: float, goal := -1.0) -> void:
	if goal < 0.0:
		if z != zoom or z != _tz:
			_far_drop()
			_tz = z
		_glide_n = -1
	else:
		_glide_n = 0
		if goal < FAR_ZOOM and goal != _tz:
			_far_behind()
			_tz = goal
	zoom = z
	_set_offscreen(offscreen_on and z >= OFFSCREEN_ZOOM)
	_set_far(farcache_on and z < FAR_ZOOM)
	_put_zoom()
	if objects != null:
		objects.set_zoom(z)

## The zoom the terrain is drawn at: the far tiles' own, else the screen's.
func _draw_zoom() -> float:
	return _tz if far else zoom

func _put_zoom() -> void:
	var z := _draw_zoom()
	_base.set_shader_parameter("zoom", z)
	for k in _live:
		(_live[k].material as ShaderMaterial).set_shader_parameter("zoom", z)
	for spr: Sprite2D in _pool:
		if spr.material != null:
			(spr.material as ShaderMaterial).set_shader_parameter("zoom", z)

func _chunk_pos(k: Vector2i) -> Vector2:
	return Vector2(k.x * CHUNK_PX - origin_x, k.y * CHUNK_PX - origin_y)

## Rebuild live chunks whose tiles the sim changed (felled trees, farmland, footprints...).
## A changed edge tile also changes the neighbours' aprons, so the 8 neighbours are rebuilt too.
## Chunk k overlaps the visible rect (unwrapped world px).
func _on_screen(k: Vector2i, cx: float, cy: float, half: Vector2) -> bool:
	var x0 := k.x * CHUNK_PX
	var y0 := k.y * CHUNK_PX
	return x0 < cx + half.x and x0 + CHUNK_PX > cx - half.x and y0 < cy + half.y and y0 + CHUNK_PX > cy - half.y

## The World has the land of every square on the screen, so that all of them can be made in one frame.
func _land_there(cx: float, cy: float, half: Vector2) -> bool:
	for y in range(maxi(floori((cy - half.y) / CHUNK_PX), 0), mini(floori((cy + half.y) / CHUNK_PX), Defs.WORLD_HEIGHT_CHUNKS - 1) + 1):
		for x in range(floori((cx - half.x) / CHUNK_PX), floori((cx + half.x) / CHUNK_PX) + 1):
			if _next_ungenerated(Vector2i(x, y)).y != -999999:
				return false
	return true

## One background generation at a time: collect a finished one, then start the nearest chunk (view +
## PREFETCH ring, plus the 1-chunk apron the builds read) that the World doesn't have yet.
func _pump_async(cx: float, cy: float, half: Vector2) -> void:
	if _task >= 0:
		if not WorkerThreadPool.is_task_completed(_task):
			return
		WorkerThreadPool.wait_for_task_completion(_task)
		_task = -1
		if _task_stale:
			_task_stale = false                   # cut for a World setup() replaced (see setup): dropped
		elif is_same(_agen.civ_sites, world.gen.civ_sites):   # lane civs: bytes cut with stale settlement sites are dropped
			_adopt(_task_key.x, _task_key.y, _task_out, _task_bio)
	if _agen == null:
		_agen = world.gen.clone()                 # never get_script().new(seed): that makes gen 1 bytes on a gen 2 world (contract 12)
	_agen.civ_sites = world.gen.civ_sites   # lane civs: clear settlement land like the sim's WorldGen (same read-only dict, no task running)
	var x0 := floori((cx - half.x) / CHUNK_PX) - PREFETCH
	var x1 := floori((cx + half.x) / CHUNK_PX) + PREFETCH
	var y0 := maxi(floori((cy - half.y) / CHUNK_PX) - PREFETCH, 0)
	var y1 := mini(floori((cy + half.y) / CHUNK_PX) + PREFETCH, Defs.WORLD_HEIGHT_CHUNKS - 1)
	var ccx := cx / CHUNK_PX - 0.5
	var ccy := cy / CHUNK_PX - 0.5
	var best := Vector2i(0, -999999)
	var best_d := INF
	for y in range(y0, y1 + 1):
		for x in range(x0, x1 + 1):
			if world.has_chunk(x, y):
				continue
			var d := Vector2(x - ccx, y - ccy).length_squared()
			if d < best_d:
				best_d = d
				best = Vector2i(x, y)
	if best.y == -999999:
		return
	_task_key = best
	var g = _agen
	var job := func():
		var r: Array = g.generate_chunk2(best.x, best.y) if g.gen_ver >= 2 else [g.generate_chunk(best.x, best.y), PackedByteArray()]
		_task_out = r[0]
		_task_bio = r[1]
	_task = WorkerThreadPool.add_task(job, false, "chunk gen")

## Hand bytes generated off the main thread to the World: World.adopt_chunk is get_chunk's own caching
## step (diffs re-applied, cache cap), so the two can't diverge (tests/test_perf.gd: byte-identical).
## `bio`: the chunk's biome bytes from generate_chunk2 (empty on gen 1: adopt_chunk ignores it).
func _adopt(cx: int, cy: int, c: PackedByteArray, bio := PackedByteArray()) -> void:
	if world.has_chunk(cx, cy) or c.is_empty():
		return                                     # the sim generated it meanwhile
	world.adopt_chunk(cx, cy, c, bio)
	adopted_total += 1

## Finish a running background task (new world / tests): never leave a task writing into a stale buffer.
func drain_async() -> void:
	if _task >= 0:
		WorkerThreadPool.wait_for_task_completion(_task)
		_task = -1
		if _task_stale:
			_task_stale = false                   # cut for a World setup() replaced: dropped
		elif is_same(_agen.civ_sites, world.gen.civ_sites):   # lane civs (see _pump_async)
			_adopt(_task_key.x, _task_key.y, _task_out, _task_bio)

func _exit_tree() -> void:
	if _road_task >= 0:
		WorkerThreadPool.wait_for_task_completion(_road_task)
		_road_task = -1
	if _task >= 0:
		WorkerThreadPool.wait_for_task_completion(_task)
		_task = -1
		_task_stale = false
	if _bake != null:
		Bake.wait_tasks()                          # never leave bake workers unwaited; the swap still runs on re-entry

func refresh_dirty() -> void:
	if world.dirty_chunks.is_empty():
		return
	var dirty: Dictionary = world.dirty_chunks.duplicate()
	world.dirty_chunks.clear()
	_road_idx_n = -1                               # roads change only through dirty chunks (sim/industry.gd _dirty)
	if _pn > 1:                 # MP: refill the merged roads before objects rebuild
		_mp_roads_n = -1
		_roads()
	for k: Vector2i in _live.keys():
		if _stale.has(k):
			continue                               # made again as a whole soon
		var hit := false
		var own := false
		for dy in range(-1, 2):
			for dx in range(-1, 2):
				if k.y + dy >= 0 and dirty.has(world.chunk_key(k.x + dx, k.y + dy)):
					hit = true
					own = own or (dx == 0 and dy == 0)
		if hit:
			_rebuild_terrain(k)
			if own and not _fback.is_empty():
				_fnew[k] = 0
			if own and objects != null:
				objects.rebuild(k)
			# A road on a chunk edge changes the joins drawn by the neighbour chunk: every hit chunk
			# re-checks its roads (redrawn only if they changed); deposits change only with their own tiles.
			_ground_refresh(k, _live[k], own)

## center_*: camera centre in unwrapped world px. view: visible size in world px.
func update_view(center_x: float, center_y: float, view: Vector2) -> void:
	if _bake != null and Bake.ready(_bake):
		_swap_bake()
	if _colony_world != world or (colony != null and colony.world != world) or (_sim != null and _sim.players.size() != _pn):
		_find_colony()
	refresh_dirty()
	if _pn > 1:
		_road_fog_step()
		if _fog_ex != null:
			_terrain_fog_step()
	_check_ground()
	var half := view * 0.5
	var whole := _whole and _bake == null
	_whole = false
	if whole:
		_hold_t0 = maxi(Time.get_ticks_msec(), 1)
		if not _land_there(center_x, center_y, half):
			whole = false
			_cover_up()
			_cover_hold()
	# Under the waiting cover: 8 ms a frame, and half of a slow machine's longer frame, so the wait stays short there too.
	# The ground and the objects share it (each half of the last frame would make every frame longer than the one before).
	# With no cover (at_once) every frame is seen: 8 ms at most for both, and of that no more than the everyday budget for
	# squares outside the screen, so the trees on it come first. Half of the frame before was one long frame after a landing.
	var now := Time.get_ticks_usec()
	var hold := 0
	var ground := budget_usec
	if _hold_t0 > 0:
		hold = HOLD_USEC
		if not whole and cover != null and is_instance_valid(cover) and not cover.fading:
			hold = clampi((now - _view_t) / 2, HOLD_USEC, HOLD_USEC_MAX)
			ground = maxi(budget_usec, hold)
	_view_t = now
	if async_gen:
		_pump_async(center_x, center_y, half)
	var x0 := floori((center_x - half.x) / CHUNK_PX) - 1
	var x1 := floori((center_x + half.x) / CHUNK_PX) + 1
	var y0 := maxi(floori((center_y - half.y) / CHUNK_PX) - 1, 0)
	var y1 := mini(floori((center_y + half.y) / CHUNK_PX) + 1, Defs.WORLD_HEIGHT_CHUNKS - 1)
	# Unload anything outside the needed range + 1 chunk of hysteresis.
	for k in _live.keys():
		if k.x < x0 - 1 or k.x > x1 + 1 or k.y < y0 - 1 or k.y > y1 + 1:
			_release(k)
	for k: Vector2i in _stale.keys():
		if not _on_screen(k, center_x, center_y, half):
			_release(k)                            # not seen: built anew like any missing chunk
	# Collect missing chunks, nearest first, then the kept ones to make again.
	var missing: Array = []
	var ccx := center_x / CHUNK_PX
	var ccy := center_y / CHUNK_PX
	for cy in range(y0, y1 + 1):
		for cx in range(x0, x1 + 1):
			var k := Vector2i(cx, cy)
			if not _live.has(k) or _stale.has(k):
				missing.append(k)
	var spent := 0
	if not missing.is_empty():
		missing.sort_custom(func(a, b):
			var sa := _stale.has(a)
			if sa != _stale.has(b):
				return not sa
			return Vector2(a.x + 0.5 - ccx, a.y + 0.5 - ccy).length_squared() < Vector2(b.x + 0.5 - ccx, b.y + 0.5 - ccy).length_squared())
		var start := Time.get_ticks_usec()
		var over := false
		for k in missing:
			if over:
				if not whole:
					break
				if not _on_screen(k, center_x, center_y, half):
					continue
			# Generate the chunk and its 8 neighbours (its apron) one per step, so a new chunk never
			# pays for several generations in one frame; build it once they all exist.
			var gen := _next_ungenerated(k)
			if gen.y != -999999 and async_gen and not _on_screen(k, center_x, center_y, half):
				continue                           # off screen: the background task will generate it
			if gen.y != -999999:
				var t0 := Time.get_ticks_usec()
				world.get_chunk(gen.x, gen.y)
				worst_gen_ms = maxf(worst_gen_ms, (Time.get_ticks_usec() - t0) / 1000.0)
			elif _stale.has(k):
				_refill(k)
			else:
				_build(k)
			spent = Time.get_ticks_usec() - start
			over = spent >= ground
	if objects != null:
		objects.update_view(Rect2(center_x - half.x - origin_x, center_y - half.y - origin_y, view.x, view.y), maxi(hold - spent, HOLD_USEC / 4) if hold > 0 else 0)
	if _hold_t0 > 0:
		_hold_step(center_x, center_y, half, hold)
	if planet != null and not planet.gen1:          # the weather follows the biome under the camera (ambient.gd)
		Ambient.view_biome = world.biome(posmod(floori(center_x / Defs.TILE_PX), Defs.WORLD_W),
				clampi(floori(center_y / Defs.TILE_PX), 0, Defs.WORLD_H - 1))
	elif Ambient.view_biome != 0:
		Ambient.view_biome = 0
	if offscreen:
		_place_offscreen(Vector2(center_x - origin_x, center_y - origin_y), view)
	if far != (farcache_on and zoom < FAR_ZOOM):
		_set_far(not far)
		_put_zoom()
	if _glide_n >= 0:
		_glide_n += 1
		if _glide_n > 2:                           # no step since: the glide was dropped halfway, so its zoom stands
			set_zoom(zoom)
	if far:
		_fhold.visible = visible                   # a hidden terrain node (bench A/B) hides its tiles too
		if visible:
			_far_update(center_x, center_y, view)
	_far_trim(view)

func _set_offscreen(on: bool) -> void:
	if on == offscreen or not is_inside_tree():
		return
	if on and _tvp == null:
		_tview = Sprite2D.new()
		_tview.name = "TerrainView"
		_tview.centered = false
		_tview.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
		_tvp = SubViewport.new()
		_tvp.name = "TerrainBuffer"
		_tvp.transparent_bg = true                 # outside the world rows: the window's clear colour, as before
		_tvp.disable_3d = true
		_tvp.gui_disable_input = true
		_tvp.canvas_item_default_texture_filter = Viewport.DEFAULT_CANVAS_ITEM_TEXTURE_FILTER_NEAREST
		_tvp.render_target_update_mode = SubViewport.UPDATE_WHEN_PARENT_VISIBLE   # not while the map / title hides the world
		_tview.add_child(_tvp)
		_tview.texture = _tvp.get_texture()
		get_parent().add_child(_tview)
		get_parent().move_child(_tview, get_index() + 1)
	offscreen = on
	_tview.visible = on
	_reparent()

## Where this node's canvas item draws: the art-resolution buffer, else the far tiles' world, else the world.
func _reparent() -> void:
	var parent: RID = get_parent().get_canvas_item()
	if offscreen:
		parent = _tvp.find_world_2d().canvas
	elif far:
		parent = _fw.canvas
	RenderingServer.canvas_item_set_parent(get_canvas_item(), parent)

# --- Far-view cache ---------------------------------------------------------------------------------

class FarTile:
	var key := Vector2i.ZERO
	var z := 1.0                                   # drawn for this zoom, px x px
	var px := 0
	var spr: Sprite2D
	var vp: SubViewport
	var dirty := true
	var anim := false
	var last := -1000000                           # process frame of the last render

func _set_far(on: bool) -> void:
	if on == far or not is_inside_tree():
		return
	if on and _fw == null:
		_fw = World2D.new()
		_fhold = Node2D.new()
		_fhold.name = "FarView"
		_fhold.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
		get_parent().add_child(_fhold)
		get_parent().move_child(_fhold, get_index() + 1)
	far = on
	if on and _spells < 2:
		_spells += 1
		_first_f = -2                              # (the next _far_update has it)
	if not on:
		_far_drop()
	_fhold.visible = on
	_reparent()

## Frames between two renders of a moving-water tile: ~FAR_MAX_HZ, never more often than FAR_REFRESH_FRAMES.
func far_period() -> int:
	if far_period_fixed > 0:
		return far_period_fixed
	return maxi(FAR_REFRESH_FRAMES, ceili(Engine.get_frames_per_second() / FAR_MAX_HZ))

## Tile side in screen px: half a chunk of world (128 px at 0.25x, 256 at 0.5x and up to 1x).
func far_tile_px() -> int:
	if far_tile > 0:
		return far_tile
	return FAR_TILE / 2 if _tz <= 0.375 else FAR_TILE

## Every tile back to the pool (zoom change / far off): the next update renders the view afresh.
func _far_drop() -> void:
	if _ftiles.is_empty() and _fback.is_empty():
		return
	far_drops += 1
	for t in _ftiles.keys():
		_far_free(t)
	for ft: FarTile in _fback:
		_far_pool(ft)
	_fback.clear()
	_fgrid.clear()
	_fnew.clear()

func _far_free(t: Vector2i) -> void:
	var ft: FarTile = _ftiles[t]
	_ftiles.erase(t)
	_far_pool(ft)

func _far_pool(ft: FarTile) -> void:
	ft.spr.visible = false
	_fpool.append(ft)

## The glide ends at another zoom: the drawn tiles stay behind the ones to come. Of the zooms before that, what
## FAR_BACK_MAX has room for: it is a limit in pixels, as a wide screen shows 160 small tiles at 0.25x, and one of those
## thrown away here would be drawn anew in the next frame.
func _far_behind() -> void:
	var n := _fback.size()
	for t: Vector2i in _ftiles.keys():
		if _ftiles[t].last < 0:
			_far_free(t)                           # never drawn
		else:
			if _ftiles[t].dirty:                   # (one beside the screen, changed and not drawn again yet)
				_far_marked(_far_rect(_ftiles[t]))
			_fback.append(_ftiles[t])
			_far_grid(_ftiles[t], 1)
	_ftiles.clear()
	n = _fback.size() - n                          # the ones on screen until now: all stay
	var over := _far_back_px() - FAR_BACK_MAX * FAR_TILE * FAR_TILE
	while over > 0 and _fback.size() > n:
		over -= _fback[0].px * _fback[0].px
		_far_grid(_fback[0], -1)
		_far_pool(_fback.pop_front())

## Hidden tiles keep their pictures for the next glide. Kept: one screen and the earlier tiles of a wheel (all a glide out
## and back again needs, so it makes none anew); the oldest of the rest go, a few a frame, while the camera stands.
func _far_trim(view: Vector2) -> void:
	if _glide_n >= 0 or not _fback.is_empty() or _fpool.is_empty():
		return
	var side := 2.0 * (FAR_MARGIN + FAR_TILE)
	var one := int((view.x * zoom + side) * (view.y * zoom + side))
	var over := -one - maxi(one, FAR_BACK_MAX * FAR_TILE * FAR_TILE)
	for ft: FarTile in _fpool:
		over += ft.px * ft.px
	for i in FAR_LET_GO:
		if over <= 0:
			return
		over -= _fpool[0].px * _fpool[0].px
		_far_let_go(_fpool.pop_front())

func _far_let_go(ft: FarTile) -> void:
	if ft == _first:
		_first = null
	ft.spr.queue_free()                            # (its viewport is its child)

## Back at the title: no picture of the world is kept.
func far_close() -> void:
	_far_drop()
	for ft: FarTile in _fpool:
		_far_let_go(ft)
	_fpool.clear()

func _far_back_px() -> int:
	return _fback.reduce(func(sum: int, ft: FarTile) -> int: return sum + ft.px * ft.px, 0)

## World px square of a tile (unwrapped), without its lap.
func _far_rect(ft: FarTile) -> Rect2:
	var tw := ft.px / ft.z
	return Rect2(Vector2(ft.key) * tw, Vector2(tw, tw))

## At their own zoom the tiles' edges stand on whole screen pixels. Scaled by a glide they stand anywhere, and where one
## tile's rounded edge and the next one's leave a hair between them, a column of pixels showed no ground for a frame.
## So under a glide the tiles are smooth and lap over their neighbours; at its end each is exact again.
func _far_soft(on: bool) -> void:
	if on == _soft:
		return
	_soft = on
	_fhold.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR if on else CanvasItem.TEXTURE_FILTER_NEAREST
	for ft: FarTile in _fback:
		_far_place(ft)
	for t in _ftiles:
		_far_place(_ftiles[t])

## Smooth and exact tiles are two ways to draw, and a renderer makes each at its first use. The far view's first frames are
## drawn behind the loading picture: one tile of them is smooth, so that nothing is left to make in the first glide.
## (Two times: the loading picture shows the far view once without the land.) It is the one in the middle of the view:
## one beside the screen is not drawn, and makes nothing.
func _far_first(frame: int, mid: Vector2i) -> void:
	if _first != null and frame != _first_f:
		_first.spr.texture_filter = CanvasItem.TEXTURE_FILTER_PARENT_NODE
		_first = null
	if _first_f == -2 and _ftiles.has(mid):
		_first_f = frame
		_first = _ftiles[mid]
		_first.spr.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR

## New tiles for this frame where the earlier ones still stand in: few while the camera glides, then by the clock.
func far_late_tiles() -> int:
	if _tz != zoom or far_period_fixed > 0 and far_fps_fixed <= 0.0:
		return FAR_GLIDE_TILES
	var fps := far_fps_fixed if far_fps_fixed > 0.0 else Engine.get_frames_per_second()
	return clampi(ceili(FAR_LATE_HZ / maxf(fps, 1.0)), FAR_GLIDE_TILES, FAR_LATE_MAX)

## _fback's tiles by their place: a new tile asks only for the few under it (a 4K window asked 416 times over 640 tiles in
## one frame of the wheel). The same place can be there twice, so it is a count.
func _far_grid(ft: FarTile, n: int) -> void:
	var tw := ft.px / ft.z
	var at: Dictionary = _fgrid.get_or_add(tw, {})
	var m: int = at.get(ft.key, 0) + n
	if m > 0:
		at[ft.key] = m
		return
	at.erase(ft.key)
	if at.is_empty():
		_fgrid.erase(tw)

## The earlier tiles show all of world rect r.
func _far_covered(r: Rect2) -> bool:
	if not r.has_area():
		return false
	var under: Array[Rect2] = []
	for tw: float in _fgrid:
		var at: Dictionary = _fgrid[tw]
		var x0 := floori(r.position.x / tw)
		var y0 := floori(r.position.y / tw)
		var x1 := maxi(x0, floori((r.end.x - 0.01) / tw))
		var y1 := maxi(y0, floori((r.end.y - 0.01) / tw))
		var all := true
		for y in range(y0, y1 + 1):
			for x in range(x0, x1 + 1):
				if at.has(Vector2i(x, y)):
					under.append(Rect2(Vector2(x, y) * tw, Vector2(tw, tw)))
				else:
					all = false
		if all:
			return true                            # tiles of one zoom join without a gap
	var left: Array[Rect2] = [r]
	for c in under:
		var next: Array[Rect2] = []
		for a: Rect2 in left:
			var i := a.intersection(c)
			if not i.has_area():
				next.append(a)
				continue
			for b: Rect2 in [Rect2(a.position, Vector2(a.size.x, i.position.y - a.position.y)),
					Rect2(a.position.x, i.end.y, a.size.x, a.end.y - i.end.y),
					Rect2(a.position.x, i.position.y, i.position.x - a.position.x, i.size.y),
					Rect2(i.end.x, i.position.y, a.end.x - i.end.x, i.size.y)]:
				if b.size.x > 0.02 and b.size.y > 0.02:   # (less: two neighbours' rounding, not a gap)
					next.append(b)
		left = next
		if left.is_empty():
			return true
	return false

func _far_marked(r: Rect2) -> void:
	for cy in range(floori(r.position.y / CHUNK_PX), floori((r.end.y - 0.01) / CHUNK_PX) + 1):
		for cx in range(floori(r.position.x / CHUNK_PX), floori((r.end.x - 0.01) / CHUNK_PX) + 1):
			_fnew[Vector2i(cx, cy)] = mini(1, _fnew.get(Vector2i(cx, cy), 1))

## What a waiting tile over world rect r has to show: 0 changed ground, 1 the ground next to it, 2 the same as the
## earlier tiles do.
func _far_rank(r: Rect2) -> int:
	var rank := 2
	if not _fnew.is_empty():
		for cy in range(floori(r.position.y / CHUNK_PX), floori((r.end.y - 0.01) / CHUNK_PX) + 1):
			for cx in range(floori(r.position.x / CHUNK_PX), floori((r.end.x - 0.01) / CHUNK_PX) + 1):
				rank = mini(rank, _fnew.get(Vector2i(cx, cy), 2))
	return rank

## Earlier tiles off the screen, or under new ones all over, go back to the pool.
func _far_back_done(vis: Rect2) -> void:
	var tw := far_tile_px() / _tz
	vis = vis.intersection(Rect2(vis.position.x, 0.0, vis.size.x, Defs.WORLD_HEIGHT_CHUNKS * CHUNK_PX))   # no tile past the world's rows
	for i in range(_fback.size() - 1, -1, -1):
		var see := _far_rect(_fback[i]).intersection(vis)
		var need := false
		if see.has_area():
			for ty in range(floori(see.position.y / tw), floori((see.end.y - 0.01) / tw) + 1):
				for tx in range(floori(see.position.x / tw), floori((see.end.x - 0.01) / tw) + 1):
					need = need or not _ftiles.has(Vector2i(tx, ty))
		if not need:
			_far_grid(_fback[i], -1)
			_far_pool(_fback[i])
			_fback.remove_at(i)

func _far_new(t: Vector2i) -> FarTile:
	var ft: FarTile
	if _fpool.is_empty():
		ft = FarTile.new()
		ft.vp = SubViewport.new()
		ft.vp.world_2d = _fw
		ft.vp.transparent_bg = true                # outside the world rows: the window's clear colour, as before
		ft.vp.disable_3d = true
		ft.vp.gui_disable_input = true
		ft.vp.canvas_item_default_texture_filter = Viewport.DEFAULT_CANVAS_ITEM_TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
		ft.vp.render_target_update_mode = SubViewport.UPDATE_DISABLED
		ft.spr = Sprite2D.new()
		ft.spr.centered = false
		ft.spr.texture_filter = CanvasItem.TEXTURE_FILTER_PARENT_NODE   # _fhold's: nearest, but smooth under a glide
		ft.spr.add_child(ft.vp)
		_fhold.add_child(ft.spr)
		ft.spr.texture = ft.vp.get_texture()
	else:
		ft = _fpool.pop_back()
		ft.spr.visible = true
	var px := far_tile_px()
	if ft.vp.size != Vector2i(px, px):
		ft.vp.size = Vector2i(px, px)
	ft.key = t
	ft.z = _tz
	ft.px = px
	ft.dirty = true
	ft.last = -1000000
	_far_place(ft)
	_ftiles[t] = ft
	return ft

## Tile t = the world square from t * FAR_TILE / zoom (unwrapped world px), drawn at screen resolution.
func _far_place(ft: FarTile) -> void:
	var lo := Vector2(ft.key) * (ft.px / ft.z) - Vector2(origin_x, origin_y)
	ft.spr.position = lo
	ft.spr.scale = Vector2.ONE * ((1.0 + FAR_LAP / ft.px) / ft.z) if _soft else Vector2.ONE / ft.z
	ft.vp.canvas_transform = Transform2D(0.0, Vector2(ft.z, ft.z), 0.0, -lo * ft.z)

func _far_render(ft: FarTile, frame: int) -> void:
	if ft.dirty:
		ft.anim = _far_anim(ft.key)
	ft.dirty = false
	ft.last = frame
	ft.vp.render_target_update_mode = SubViewport.UPDATE_ONCE
	far_renders += 1

## Keep the tiles of the view + FAR_MARGIN; render new / changed on-screen ones now, FAR_PREFETCH margin ones
## per frame, and the oldest moving-water ones so each refreshes about every far_period() frames.
func _far_update(center_x: float, center_y: float, view: Vector2) -> void:
	_far_soft(_tz != zoom or not _fback.is_empty())
	var tw := far_tile_px() / _tz
	var vis := Rect2(Vector2(center_x, center_y) - view * 0.5, view)
	var keep := vis.grow(FAR_MARGIN / zoom)
	var rows := ceili(Defs.WORLD_HEIGHT_CHUNKS * CHUNK_PX / tw) - 1
	var tx0 := floori(keep.position.x / tw)
	var tx1 := floori(keep.end.x / tw)
	var ty0 := maxi(floori(keep.position.y / tw), 0)
	var ty1 := mini(floori(keep.end.y / tw), rows)
	for t: Vector2i in _ftiles.keys():
		if t.x < tx0 - 1 or t.x > tx1 + 1 or t.y < ty0 - 1 or t.y > ty1 + 1:
			_far_free(t)
	var vx0 := floori(vis.position.x / tw)
	var vx1 := floori(vis.end.x / tw)
	var vy0 := floori(vis.position.y / tw)
	var vy1 := floori(vis.end.y / tw)
	var frame := Engine.get_process_frames()
	var pre := FAR_PREFETCH
	var moving: Array = []
	var late: Array = []                           # new ones the earlier tiles still stand in for: [rank, distance, tile]
	var mid := vis.get_center() / tw - Vector2(0.5, 0.5)
	for ty in range(ty0, ty1 + 1):
		for tx in range(tx0, tx1 + 1):
			var t := Vector2i(tx, ty)
			var on := tx >= vx0 and tx <= vx1 and ty >= vy0 and ty <= vy1
			var ft: FarTile = _ftiles.get(t)
			if ft == null or ft.dirty:
				if not on:
					if pre <= 0 or not _fback.is_empty():
						continue
					pre -= 1
				if ft == null and on and not _fback.is_empty() and _far_covered(Rect2(Vector2(t) * tw, Vector2(tw, tw)).intersection(vis)):
					late.append([_far_rank(Rect2(Vector2(t) * tw, Vector2(tw, tw))), Vector2(t).distance_squared_to(mid), t])
					continue
				if ft == null:
					ft = _far_new(t)
				_far_render(ft, frame)
			elif on and ft.anim and ft.last != frame:
				moving.append(ft)
	if not _fback.is_empty():
		late.sort_custom(func(a, b): return a[0] < b[0] or a[0] == b[0] and a[1] < b[1])
		for i in mini(late.size(), far_late_tiles()):
			_far_render(_far_new(late[i][2]), frame)
		_far_back_done(vis)
		if _fback.is_empty():
			_fnew.clear()
		_far_soft(_tz != zoom or not _fback.is_empty())
	_far_first(frame, Vector2i((vis.get_center() / tw).floor()))
	if moving.is_empty():
		return
	moving.sort_custom(func(a, b): return a.last < b.last)
	var period := far_period()
	var quota := ceili(float(moving.size()) / period)
	for i in mini(quota, moving.size()):
		var ft: FarTile = moving[i]
		if frame - ft.last < period:
			break                                  # the rest are fresher (just after a burst of new tiles)
		_far_render(ft, frame)

## The tiles over unwrapped world rect r need a new render (their chunks' terrain or ground changed).
func _far_dirty(r: Rect2) -> void:
	if _ftiles.is_empty():
		return
	var tw := far_tile_px() / _tz
	for ty in range(floori(r.position.y / tw), floori((r.end.y - 0.01) / tw) + 1):
		for tx in range(floori(r.position.x / tw), floori((r.end.x - 0.01) / tw) + 1):
			var ft: FarTile = _ftiles.get(Vector2i(tx, ty))
			if ft != null:
				ft.dirty = true

## Chunk k's terrain changed: its square. Ground (roads, deposits) may draw a few px past it: `pad` world px.
func _far_dirty_chunk(k: Vector2i, pad := 0.0) -> void:
	if pad == 0.0:
		_fanim.erase(k)                            # its ids may have changed
	if not _fback.is_empty() and not _fnew.has(k):
		_fnew[k] = 1                               # the earlier tiles show it as it was: its new ones come first
	_far_dirty(Rect2(Vector2(k) * CHUNK_PX, Vector2(CHUNK_PX, CHUNK_PX)).grow(pad))

## A tile moves when a motion cell under it has water that animates at far zoom.
func _far_anim(t: Vector2i) -> bool:
	var tw := far_tile_px() / _tz
	var a := Vector2(t) * tw
	var cw := float(FAR_CELL * Defs.TILE_PX)
	var per := Defs.CHUNK_SIZE / FAR_CELL
	for cy in range(floori(a.y / cw), floori((a.y + tw - 0.01) / cw) + 1):
		for cx in range(floori(a.x / cw), floori((a.x + tw - 0.01) / cw) + 1):
			var k := Vector2i(floori(float(cx) / per), floori(float(cy) / per))
			if (_chunk_motion(k) >> (posmod(cx, per) + per * posmod(cy, per))) & 1:
				return true
	return false

## Below 1x the shader animates only the foam band (water within ~4.5 px of land) and the sway on the
## deep-shelf drop (dv ~0.5); both read only the 3x3 tiles around a pixel. Chunk k's motion mask: bit
## (cx + 4 cy) set when 8x8-tile cell (cx, cy) plus a 1-tile apron holds water AND land, or shelf AND deep
## water. All-land, all-shelf and all-deep cells are still pictures. No water table: every cell moves.
func _chunk_motion(k: Vector2i) -> int:
	if not _live.has(k):
		return 0
	var m = _fanim.get(k)
	if m != null:
		return m
	_far_kinds()
	var per := Defs.CHUNK_SIZE / FAR_CELL
	var bits := 0
	if _fkind.is_empty():
		bits = (1 << (per * per)) - 1               # never frozen water
	else:
		var ids := id_map(k)
		for cy in per:
			for cx in per:
				var seen := 0                           # bit 0 land, bit 1 shelf, bit 2 deep
				for y in range(cy * FAR_CELL, cy * FAR_CELL + FAR_CELL + 2):   # map rows = tile rows - 1 .. + FAR_CELL
					var row := y * MAP
					for x in range(cx * FAR_CELL, cx * FAR_CELL + FAR_CELL + 2):
						seen |= 1 << _fkind[ids[row + x]]
					if seen == 7:
						break
				if ((seen & 1) != 0 and (seen & 6) != 0) or (seen & 6) == 6:
					bits |= 1 << (cx + per * cy)
	_fanim[k] = bits
	return bits

## id byte (id | 128 deep) -> 0 land, 1 shelf water, 2 deep water, from the material's water words.
func _far_kinds() -> void:
	if _fkind_of == _base:
		return
	_fkind_of = _base
	_fanim.clear()
	var words := []
	var any := false
	for w in TM.WATER_WORDS:
		var v = _base.get_shader_parameter(w) if _base != null else null
		var iv: int = int(v) if v != null else 0
		words.append(iv)
		any = any or iv != 0
	_fkind = PackedByteArray()
	if not any:
		return
	_fkind.resize(256)
	for b in 256:
		var id := b & 127
		var water: bool = ((int(words[id >> 5]) >> (id & 31)) & 1) == 1
		_fkind[b] = 0 if not water else (2 if (b & 128) != 0 else 1)

## Buffer = the view (world px, local to the floating origin) + 2 px each side, snapped to whole art px,
## so buffer texel (i, j) is art px tl + (i, j) and the sprite puts it back at exactly that spot.
func _place_offscreen(center: Vector2, view: Vector2) -> void:
	var tl := (center - view * 0.5).floor() - Vector2(2, 2)
	var sz := Vector2i(view.ceil()) + Vector2i(5, 5)
	if _tvp.size != sz:
		_tvp.size = sz
	_tvp.canvas_transform = Transform2D(0.0, -tl)
	_tview.position = tl

## First chunk of k's 3x3 block (inside the world rows) that isn't generated yet, else y = -999999.
func _next_ungenerated(k: Vector2i) -> Vector2i:
	for dy in [0, -1, 1]:
		var cy: int = k.y + dy
		if cy < 0 or cy >= Defs.WORLD_HEIGHT_CHUNKS:
			continue
		for dx in [0, -1, 1]:
			if not world.has_chunk(k.x + dx, cy):
				return Vector2i(k.x + dx, cy)
	return Vector2i(0, -999999)

## The 34x34 id map of chunk k: its tiles plus a 1-tile apron from the 8 neighbours (x wraps,
## rows above the top / below the bottom of the world are ice, as World.tile says).
func id_map(k: Vector2i) -> PackedByteArray:
	var n := Defs.CHUNK_SIZE
	var ice := PackedByteArray()
	ice.resize(MAP)
	ice.fill(Defs.Terrain.ICE)
	var ids := PackedByteArray()
	for dy in range(-1, 2):
		var cy := k.y + dy
		if cy < 0 or cy >= Defs.WORLD_HEIGHT_CHUNKS:
			ids.append_array(ice)                        # above the top / below the bottom: ice
			continue
		var w: PackedByteArray = world.get_chunk(k.x - 1, cy) if _fog_ex == null else view_chunk(k.x - 1, cy)
		var c: PackedByteArray = world.get_chunk(k.x, cy) if _fog_ex == null else view_chunk(k.x, cy)
		var e: PackedByteArray = world.get_chunk(k.x + 1, cy) if _fog_ex == null else view_chunk(k.x + 1, cy)
		var sy0 := 0 if dy == 0 else (n - 1 if dy < 0 else 0)
		var sy1 := n - 1 if dy == 0 else sy0
		for sy in range(sy0, sy1 + 1):
			var row := sy * n
			ids.append(w[row + n - 1])
			ids.append_array(c.slice(row, row + n))
			ids.append(e[row])
	_stump_floor(ids)
	if not world.decks.is_empty():
		_deck_water(k, ids)
	var deep := _deep_mask(k, ids)
	if not (planet == null or planet.gen1):
		ids = _mat_ids(k, ids)
	if not deep.is_empty():
		for i in deep.size():
			if deep[i] != 0:
				ids[i] |= 128   # terrain.gdshader deep_at: bit 7 = deep ocean (material ids stay < 128)
	return ids

## A stump stands on its tree's forest floor (lane v021-treefall2): the ground stays until the stump is dug out (or
## regrows into the tree), instead of flipping to grass in the felling frame, under the tree that has only begun to
## tip. Native finds, so a map with no stump costs one scan.
## v0.2.2: a bridge deck is GRAVEL in the sim (open ground); the ground under it is drawn as the water it spans
## (game/bridge_layer.gd draws the bridge). Only the decks inside this map's 34x34 window are touched.
func _deck_water(k: Vector2i, ids: PackedByteArray) -> void:
	var n := Defs.CHUNK_SIZE
	var side := n + 2
	var x0 := k.x * n - 1
	var y0 := k.y * n - 1
	for tk in world.decks:
		var p := Defs.key_tile(int(tk))
		var dx := posmod(p.x - x0, Defs.WORLD_W)
		var dy := p.y - y0
		if dx < side and dy >= 0 and dy < side:
			ids[dy * side + dx] = Defs.Terrain.WATER

static func _stump_floor(ids: PackedByteArray) -> void:
	var j := ids.find(Defs.Terrain.STUMP)
	while j >= 0:
		ids[j] = Defs.Terrain.FOREST
		j = ids.find(Defs.Terrain.STUMP, j + 1)

## OCEANS (gen 2): 1 on each water tile of the 34x34 map that is deep ocean (world_gen.ocean_deep_rect), else 0;
## empty when there is none (gen 1, or no water in the map). Baked once per chunk fill, like the ids.
func _deep_mask(k: Vector2i, ids: PackedByteArray) -> PackedByteArray:
	if world.gen.gen_ver < 2 or not ids.has(Defs.Terrain.WATER):
		return PackedByteArray()
	var n := Defs.CHUNK_SIZE
	var m: PackedByteArray = world.gen.ocean_deep_rect(posmod(k.x, Defs.WORLD_WIDTH_CHUNKS) * n - 1, k.y * n - 1, MAP, MAP)
	var any := false
	for i in m.size():
		if m[i] != 0:
			if ids[i] == Defs.Terrain.WATER:
				any = true
			else:
				m[i] = 0
	return m if any else PackedByteArray()

## Gen 2: terrain ids -> material ids by each tile's biome row (Planet.lut, BIOMES_CONTRACT.md section 7), reading
## the same slices of the 3x3 biome chunks that id_map reads of the terrain. A chunk in one biome maps by its row
## without reading its bytes; a neighbourhood all in row 0 is returned as is (ids 0-15 are row 0's).
func _mat_ids(k: Vector2i, ids: PackedByteArray) -> PackedByteArray:
	var n := Defs.CHUNK_SIZE
	var sl := PackedInt32Array()
	sl.resize(9)
	var any := false
	for dy in range(-1, 2):
		for dx in range(-1, 2):
			var s := _chunk_slot(k.x + dx, k.y + dy)
			sl[(dy + 1) * 3 + dx + 1] = s
			any = any or s != 0
	if not any:
		return ids
	var lut: PackedByteArray = planet.lut
	var so: PackedByteArray = planet.row_of
	var none := PackedByteArray()
	var i := 0
	for dy in range(-1, 2):
		var cy := k.y + dy
		if cy < 0 or cy >= Defs.WORLD_HEIGHT_CHUNKS:
			i += MAP                                     # the ice row beyond the poles: row 0
			continue
		var sw := sl[(dy + 1) * 3]
		var sc := sl[(dy + 1) * 3 + 1]
		var se := sl[(dy + 1) * 3 + 2]
		var bw: PackedByteArray = world.biome_chunk(k.x - 1, cy) if sw < 0 else none
		var bc: PackedByteArray = world.biome_chunk(k.x, cy) if sc < 0 else none
		var be: PackedByteArray = world.biome_chunk(k.x + 1, cy) if se < 0 else none
		var sy0 := 0 if dy == 0 else (n - 1 if dy < 0 else 0)
		var sy1 := n - 1 if dy == 0 else sy0
		for sy in range(sy0, sy1 + 1):
			var row := sy * n
			var s := sw if sw >= 0 else int(so[bw[row + n - 1]])
			ids[i] = lut[(s << 4) | ids[i]]
			i += 1
			if sc == 0:
				i += n
			elif sc > 0:
				var b := sc << 4
				for x in n:
					ids[i] = lut[b | ids[i]]
					i += 1
			else:
				for x in n:
					ids[i] = lut[(int(so[bc[row + x]]) << 4) | ids[i]]
					i += 1
			s = se if se >= 0 else int(so[be[row]])
			ids[i] = lut[(s << 4) | ids[i]]
			i += 1
	return ids

## The terrain bytes the view draws for chunk (cx, cy) (cx wraps). N=1 / no exploration: World.get_chunk's own array.
## MP: a tile the world changed (World._diff_by_chunk) on a cell I have not explored (MeView.sees_built false; read
## here as the chunk's explored bits, the same test) shows its generated terrain, so a rival's footprint, stumps or
## fields stay hidden until I explore there. A copy only for chunks hiding something, cached until the chunk's edits
## (World.edit_ver) or my explored bits there change. Read-only on the sim.
func view_chunk(cx: int, cy: int) -> PackedByteArray:
	var c: PackedByteArray = world.get_chunk(cx, cy)
	if _fog_ex == null:
		return c
	var ck: int = world.chunk_key(cx, cy)
	var dk = world._diff_by_chunk.get(ck)
	if dk == null or dk.is_empty():
		return c
	var em: int = Explore._mask(_fog_ex.masks.get(ck, 0))
	if em == -1:
		return c                                   # every cell explored: the world as it is
	var ev: int = int(world.edit_ver.get(ck, 0))
	var e = _fog_cache.get(ck)
	if e != null and e[1] == em and e[2] == ev:
		return c if e[0] == null else e[0]
	var out := PackedByteArray()
	var hid := 0
	var ww := Defs.WORLD_W
	var n := Defs.CHUNK_SIZE
	for tk: int in dk:
		var bit := Explore._tile_bit(tk)
		if em & bit != 0:
			continue                               # explored: the changed tile shows as it is now
		if hid == 0:
			out = c.duplicate()
		var b = _fog_base.get(tk)
		if b == null:
			if _fog_base.size() >= FOG_BASE_MAX:
				_fog_base.clear()
			b = world.base_tile(tk % ww, tk / ww)
			_fog_base[tk] = b
		out[((tk / ww) % n) * n + (tk % ww) % n] = b
		hid |= bit
	if _fog_cache.size() >= FOG_CACHE_MAX:
		_fog_cache.clear()
		_fog_all = true                            # drawn chunks re-fill next update (their hidden bits are gone)
	_fog_cache[ck] = [out if hid != 0 else null, em, ev, hid]
	return out if hid != 0 else c

## MP fog: (re)bind MY explore after a colony lookup (MP on / off, me changed, new world). Drawn chunks re-fill
## (terrain and objects) when the binding changed; N=1 -> N=1 does nothing.
func _fog_bind() -> void:
	var fx = MeView.explore(_sim, me) if _pn > 1 and _sim != null else null
	if objects != null and "fog" in objects:
		objects.fog = self if fx != null else null
	if fx == _fog_ex and _fog_world == world:
		return
	var had := _fog_ex != null or fx != null
	_fog_ex = fx
	_fog_cache.clear()
	if _fog_world != world:
		_fog_base.clear()
		_fog_world = world
	_fog_ver = -1
	_fog_wait = 0
	if had:
		for k: Vector2i in _live:
			if _stale.has(k):
				continue                           # a re-attach: update_view makes it again
			_fill(k, _live[k])
			if objects != null:
				objects.rebuild(k)

## The material row of chunk (cx, cy)'s one biome, or -1 when it holds several (cached: biomes never change in play).
func _chunk_slot(cx: int, cy: int) -> int:
	if cy < 0 or cy >= Defs.WORLD_HEIGHT_CHUNKS:
		return 0
	var key: int = world.chunk_key(cx, cy)
	var s = _slot_cache.get(key)
	if s == null:
		var b: PackedByteArray = world.biome_chunk(cx, cy)
		s = int(planet.row_of[b[0]]) if b.count(b[0]) == b.size() else -1
		if _slot_cache.size() >= 65536:
			_slot_cache.clear()
		_slot_cache[key] = s
	return s

func _build(k: Vector2i) -> void:
	var t0 := Time.get_ticks_usec()
	var had: bool = world.has_chunk(k.x, k.y)
	world.get_chunk(k.x, k.y)
	if not had:
		worst_gen_ms = maxf(worst_gen_ms, world.last_gen_usec / 1000.0)
	var spr: Sprite2D
	if _pool.is_empty():
		spr = Sprite2D.new()
		spr.centered = false
		spr.region_enabled = true
		spr.region_rect = Rect2(1, 1, Defs.CHUNK_SIZE, Defs.CHUNK_SIZE)
		spr.scale = Vector2(Defs.TILE_PX, Defs.TILE_PX)
		spr.material = _base.duplicate()
		(spr.material as ShaderMaterial).set_shader_parameter("zoom", _draw_zoom())
		for road in [false, true]:                 # child 0 = deposits, child 1 = roads (drawn over them)
			var g := Ground.new()
			g.r = self
			g.road = road
			g.scale = Vector2.ONE / Defs.TILE_PX       # world px inside the chunk sprite (scale TILE_PX)
			g.texture_repeat = CanvasItem.TEXTURE_REPEAT_DISABLED if road else CanvasItem.TEXTURE_REPEAT_PARENT_NODE
			g.visible = false
			spr.add_child(g)
		add_child(spr)
	else:
		spr = _pool.pop_back()
		if spr.material == null:
			spr.material = _base.duplicate()
			(spr.material as ShaderMaterial).set_shader_parameter("zoom", _draw_zoom())
		spr.visible = true
	_live[k] = spr
	spr.position = _chunk_pos(k)
	_fill(k, spr)
	_ground_refresh(k, spr, true)
	if objects != null:
		objects.build(k)
	built_total += 1
	var ms := (Time.get_ticks_usec() - t0) / 1000.0
	build_ms_total += ms
	worst_build_ms = maxf(worst_build_ms, ms)

## A chunk kept by setup(.., keep): the same as _build on the sprite it has. Its objects stay up until the new ones are ready.
func _refill(k: Vector2i) -> void:
	_stale.erase(k)
	_fill(k, _live[k])
	_ground_refresh(k, _live[k], true)
	if objects != null:
		objects.build(k)

func _rebuild_terrain(k: Vector2i) -> void:
	_fill(k, _live[k])

func _fill(k: Vector2i, spr: Sprite2D) -> void:
	var img := Image.create_from_data(MAP, MAP, false, Image.FORMAT_R8, id_map(k))
	if spr.texture == null:
		spr.texture = ImageTexture.create_from_image(img)
	else:
		(spr.texture as ImageTexture).update(img)
	var wx := posmod(k.x, Defs.WORLD_WIDTH_CHUNKS) * Defs.CHUNK_SIZE - 1
	(spr.material as ShaderMaterial).set_shader_parameter("origin_tiles", Vector2(wx, k.y * Defs.CHUNK_SIZE - 1))
	_far_dirty_chunk(k)

func _release(k: Vector2i) -> void:
	var spr: Sprite2D = _live[k]
	_live.erase(k)
	_stale.erase(k)
	spr.visible = false
	_pool.append(spr)
	_far_dirty_chunk(k)
	if objects != null:
		objects.release(k)

# --- Ground overlay: ore deposits + roads ---------------------------------------------------------

## The world a sim plays in (stand-in sims in tests carry it only on their colony).
func _sim_world(s):
	if s.colony != null:
		return s.colony.world
	return s.world if "world" in s else null

## The colony whose deposits/roads to draw: `colony` if main set it for this world, else the `sim` of the
## nearest ancestor that has one (main). Without one (bare renderer in tests) deposits draw fresh, no roads.
func _find_colony() -> void:
	_colony_world = world
	var was_mp := _pn > 1
	if was_mp or (_sim != null and _sim.players.size() > 1):
		colony = null                             # MP: re-pick (me or the player list changed)
	if colony == null or colony.world != world:
		colony = null
		var n := get_parent()
		while n != null:
			if "sim" in n:
				var s = n.get("sim")
				if s != null and "colony" in s and _sim_world(s) == world:
					_sim = s if "players" in s else null    # stand-in sims (tests) have no player list: N=1
					_pn = s.players.size() if _sim != null else 1
					colony = MeView.colony(s, me) if _pn > 1 else s.colony
					break
			n = n.get_parent()
	_mp_roads_n = -1
	if objects != null:
		objects.roads = _roads() if (_pn > 1 if colony == null else "roads" in colony) else null   # grass decor skips road tiles
	_road_idx_n = -1
	_spent.clear()
	_blocked_n = -1
	if was_mp or _pn > 1:                         # MP: my colony / the road set changed under drawn chunks
		_fog_bind()
		for k: Vector2i in _live:
			if not _stale.has(k):
				_ground_refresh(k, _live[k], true)

## The roads to draw: my colony's at N=1 (same dict as before); in MP every colony's, merged into one dict
## that is refilled only when a colony's road count changes (or refresh_dirty marks it stale).
func _roads() -> Dictionary:
	if _pn <= 1 or _sim == null:
		return colony.roads
	var tot := 0
	for p in _sim.players:
		if p.colony != null:
			tot += p.colony.roads.size()
	if tot != _mp_roads_n:
		_mp_roads.clear()
		_road_fogc.clear()
		_road_fogk.resize(0)
		_road_cur = 0
		_road_wait = 0
		var ex = MeView.explore(_sim, me)
		if ex != _road_ex or _road_seen.size() > ROAD_SEEN_MAX:
			_road_ex = ex
			_road_seen.clear()
		_road_ver = int(ex.version) if ex != null else 0
		var mine := me if me >= 0 and me < _sim.players.size() else 0
		var ww := Defs.WORLD_W
		var cw := ww / Explore.CELL
		for pid in _sim.players.size():
			var rc = _sim.players[pid].colony
			if rc == null:
				continue
			var r: Dictionary = rc.roads
			if pid == mine:
				_mp_roads.merge(r)
				continue
			for tk: int in r:
				if _road_seen.has(tk):
					_mp_roads[tk] = 1
					continue
				var tx := tk % ww
				var ty := tk / ww
				var ck := (ty / Explore.CELL) * cw + tx / Explore.CELL
				var lst = _road_fogc.get(ck)
				if lst == null:
					if MeView.sees_built(ex, tx, ty):
						_road_seen[tk] = true
						_mp_roads[tk] = 1
						continue
					lst = []
					_road_fogc[ck] = lst
					_road_fogk.append(ck)
				lst.append(tk)
		_mp_roads_n = tot
		_road_idx_n = -1
	return _mp_roads

## MP: rival road tiles come out of fog once I explore them. A pass over the fogged explore cells (one check
## per cell: a cell is explored as a whole) starts at most every ROAD_FOG_FRAMES updates and only when my
## explore changed, ROAD_FOG_SLICE cells per update; only live chunks that gained a road (and neighbours,
## whose road joins cross the edge) re-record. Allocates nothing unless a road comes out of fog.
func _road_fog_step() -> void:
	if _road_fogk.is_empty() or _sim == null:
		return
	var ex = MeView.explore(_sim, me)
	if ex != _road_ex:
		_colony_world = null                      # explore replaced (load / reset): re-pick + refill next update
		return
	if _road_cur == 0:
		_road_wait += 1
		var v: int = int(ex.version) if ex != null else 0
		if _road_wait < ROAD_FOG_FRAMES or v == _road_ver:
			return
		_road_wait = 0
		_road_ver = v
	var ww := Defs.WORLD_W
	var i := _road_cur
	var budget := ROAD_FOG_SLICE
	while budget > 0 and i < _road_fogk.size():
		budget -= 1
		var ck: int = _road_fogk[i]
		var lst: Array = _road_fogc[ck]
		var t0: int = lst[0]
		if not MeView.sees_built(ex, t0 % ww, t0 / ww):
			i += 1
			continue
		for tk: int in lst:
			_road_seen[tk] = true
			_mp_roads[tk] = 1
			_road_hit[world.chunk_key((tk % ww) / Defs.CHUNK_SIZE, (tk / ww) / Defs.CHUNK_SIZE)] = true
		_road_fogc.erase(ck)
		var last := _road_fogk.size() - 1
		_road_fogk[i] = _road_fogk[last]
		_road_fogk.resize(last)
	_road_cur = i if i < _road_fogk.size() else 0
	if _road_hit.is_empty():
		return
	_road_idx_n = -1
	for k: Vector2i in _live:
		if _stale.has(k):
			continue
		var own := _road_hit.has(world.chunk_key(k.x, k.y))
		var hit := own
		if not own:
			for dy in range(-1, 2):
				for dx in range(-1, 2):
					if k.y + dy >= 0 and _road_hit.has(world.chunk_key(k.x + dx, k.y + dy)):
						hit = true
		if hit:
			if own and objects != null:
				objects.rebuild(k)
			_ground_refresh(k, _live[k], own)
	_road_hit.clear()

## MP fog: hidden changed tiles come out of fog once I explore their cell (explored land only grows). A pass at most
## every TERRAIN_FOG_FRAMES updates and only when my explore changed: one bit test per cached chunk that hides
## something. Drawn chunks whose hidden tiles were explored re-fill (and their neighbours, whose aprons read them),
## their objects rebuild; deposits re-check where a rival footprint in fog was drawn over. Allocates nothing idle.
func _terrain_fog_step() -> void:
	if MeView.explore(_sim, me) != _fog_ex:
		_colony_world = null                      # explore replaced (load / reset): re-bind on the next update
		return
	if _fog_all:
		_fog_all = false
		_fog_ver = -1
		for k: Vector2i in _live:
			_fill(k, _live[k])
			if objects != null:
				objects.rebuild(k)
			_ground_refresh(k, _live[k], true)
		return
	_fog_wait += 1
	var v: int = int(_fog_ex.version)
	if _fog_wait < TERRAIN_FOG_FRAMES or v == _fog_ver:
		return
	_fog_wait = 0
	_fog_ver = v
	for ck: int in _fog_cache:
		var hid: int = _fog_cache[ck][3]
		if hid != 0 and Explore._mask(_fog_ex.masks.get(ck, 0)) & hid != 0:
			_fog_hit[ck] = true
	for k: Vector2i in _live:
		if _stale.has(k):
			continue
		var spr: Sprite2D = _live[k]
		var own := _fog_hit.has(world.chunk_key(k.x, k.y))
		var hit := own
		if not own and not _fog_hit.is_empty():
			for dy in range(-1, 2):
				for dx in range(-1, 2):
					if k.y + dy >= 0 and _fog_hit.has(world.chunk_key(k.x + dx, k.y + dy)):
						hit = true
		if hit:
			_fill(k, spr)
		if own and objects != null:
			objects.rebuild(k)
		if spr.get_child_count() >= 2:
			var g: Ground = spr.get_child(0)
			if own or g.fog_hits > 0:
				if _ground_set(g, _deposit_items(k, g)):
					_far_dirty_chunk(k, GROUND_PAD)
	_fog_hit.clear()

## Cheap per-update look for deposit changes that mark no chunk dirty: a building footprint placed or
## removed (world.blocked size, every call) and deposits used up (colony.mined, every SPENT_CHECK_FRAMES).
## Only chunks whose deposit state really changed re-record their deposit layer.
func _check_ground() -> void:
	var bn: int = world.blocked.size()
	var blocked_changed := bn != _blocked_n
	_blocked_n = bn
	var fresh := {}
	_spent_tick += 1
	if _spent_tick >= SPENT_CHECK_FRAMES and colony != null:
		_spent_tick = 0
		for id in colony.mined:
			if not _spent.has(id) and colony.deposit_left(int(id)) == 0:
				_spent[id] = true
				fresh[int(id)] = true
	if not blocked_changed and fresh.is_empty():
		return
	for k: Vector2i in _live:
		if _stale.has(k):
			continue
		var g: Ground = _live[k].get_child(0)
		if g.dep_ids.is_empty():
			continue
		var redo := false
		for id in g.dep_ids:
			if fresh.has(id):
				redo = true
				break
		if not redo and blocked_changed:
			var hits := 0
			for tk in g.dep_keys:
				if world.blocked.has(tk):
					hits += 1
			redo = hits != g.blocked_hits
		if redo and _ground_set(g, _deposit_items(k, g)):
			_far_dirty_chunk(k, GROUND_PAD)

## Recompute chunk k's ground items (deposits too when `deps`); a layer re-records only if they changed.
func _ground_refresh(k: Vector2i, spr: Sprite2D, deps: bool) -> void:
	if spr.get_child_count() < 2:
		return
	var changed := false
	if deps:
		var gd: Ground = spr.get_child(0)
		changed = _ground_set(gd, _deposit_items(k, gd))
	if _ground_set(spr.get_child(1), _road_items(k)) or changed:
		_far_dirty_chunk(k, GROUND_PAD)

## True when the layer's items changed (it re-records).
func _ground_set(g: Ground, items: Array) -> bool:
	if items == g.items:
		return false
	g.items = items
	g.visible = not items.is_empty()
	if items.is_empty():
		g.drawn = 0
	else:
		g.queued += 1
		g.queue_redraw()
	return true

## Deposit tiles of chunk k to draw: [kind, wx, y, lx, ly, spent, clip]. Deposit cells (16x16) sit inside
## one chunk, but tiles are filtered to the chunk anyway. Skips tiles under a building footprint or a road.
## Also records on `g` the deposit ids, tile keys and covered-tile count _check_ground compares.
func _deposit_items(k: Vector2i, g: Ground) -> Array:
	var n := Defs.CHUNK_SIZE
	var x0 := k.x * n
	var y0 := k.y * n
	var out: Array = []
	var ids: Array = []
	var keys: Array = []
	var hits := 0
	var fog := 0
	var roads: Dictionary = _roads() if colony != null or _pn > 1 else {}
	var deps: Array = world.deposits_in_rect(x0, y0, n, n)
	if deps.is_empty():
		g.dep_ids = ids
		g.dep_keys = keys
		g.blocked_hits = 0
		g.fog_hits = 0
		return out
	var above := _rows_above(k)
	var row0 := y0 * Defs.WORLD_W
	for d: Dictionary in deps:
		var id := int(d.id)
		var kind := int(d.kind)
		var spent: bool = colony != null and colony.deposit_left(id) == 0
		var any := false
		for t: Vector2i in d.tiles:
			var lx := posmod(t.x - x0, Defs.WORLD_W)
			var ly := t.y - y0
			if lx >= n or ly < 0 or ly >= n:
				continue
			any = true
			var tk: int = row0 + ly * Defs.WORLD_W + t.x       # Defs.tkey (t.x is wrapped)
			keys.append(tk)
			if world.blocked.has(tk):
				hits += 1
				if _fog_ex == null or MeView.sees_built(_fog_ex, t.x, t.y):
					continue
				fog += 1                                   # MP fog: a footprint on land I have not explored hides no ore
			if roads.has(tk):
				continue
			out.append([kind, t.x, t.y, lx, ly, spent, CLIFF_PX if above[ly * n + lx] == Defs.Terrain.MOUNTAIN else 0])
		if any:
			ids.append(id)
	g.dep_ids = ids
	g.dep_keys = keys
	g.blocked_hits = hits
	g.fog_hits = fog
	return out

## Road tiles of chunk k: [lx, ly, wx, y, neighbour mask (NB_* bits, across chunk edges), clip].
func _road_items(k: Vector2i) -> Array:
	if (colony == null and _pn <= 1) or _roads().is_empty():
		return []
	var roads: Dictionary = _roads()
	if _road_idx_n != roads.size():
		_road_idx.clear()
		for tk: int in roads:
			var ck: int = world.chunk_key((tk % Defs.WORLD_W) / Defs.CHUNK_SIZE, (tk / Defs.WORLD_W) / Defs.CHUNK_SIZE)
			if not _road_idx.has(ck):
				_road_idx[ck] = []
			_road_idx[ck].append(tk)
		_road_idx_n = roads.size()
	var lst = _road_idx.get(world.chunk_key(k.x, k.y))
	if lst == null:
		return []
	var n := Defs.CHUNK_SIZE
	var ww := Defs.WORLD_W
	var x0 := posmod(k.x * n, ww)
	var y0 := k.y * n
	var above := _rows_above(k)
	var out: Array = []
	for tk: int in lst:
		var x := tk % ww
		var y := tk / ww
		var lx := x - x0
		var ly := y - y0
		var row := tk - x                          # neighbour keys inline (Defs.tkey; x wraps)
		var xw := posmod(x - 1, ww)
		var xe := posmod(x + 1, ww)
		var mask := 0
		if roads.has(row - ww + x): mask |= 1
		if roads.has(row + xe): mask |= 2
		if roads.has(row + ww + x): mask |= 4
		if roads.has(row + xw): mask |= 8
		if roads.has(row - ww + xe): mask |= 16
		if roads.has(row + ww + xe): mask |= 32
		if roads.has(row + ww + xw): mask |= 64
		if roads.has(row - ww + xw): mask |= 128
		out.append([lx, ly, x, y, mask, CLIFF_PX if above[ly * n + lx] == Defs.Terrain.MOUNTAIN else 0])
	return out

## Terrain of the tile above each tile of chunk k (row-major 32x32: the chunk's rows shifted down one,
## the first row from the chunk above; ice above the world). For the cliff check, no per-tile lookups.
func _rows_above(k: Vector2i) -> PackedByteArray:
	var n := Defs.CHUNK_SIZE
	var c: PackedByteArray = world.get_chunk(k.x, k.y)
	var top := PackedByteArray()
	if k.y > 0:
		var cn: PackedByteArray = world.get_chunk(k.x, k.y - 1)
		top = cn.slice((n - 1) * n, n * n)
	else:
		top.resize(n)
		top.fill(Defs.Terrain.ICE)
	top.append_array(c.slice(0, (n - 1) * n))
	return top

## Draw callback of a deposit layer: the IndustryDraw decal of each tile (IndustryDraw.draw_deposit's
## variant rule, size, origin and SPENT modulate, with the name and ArtSet lookups cached: they cost
## ~15 us a decal); under a cliff only the part below the cliff face. Returns the tiles drawn.
func _draw_deposits(g: Ground) -> int:
	var t0 := Time.get_ticks_usec()
	if _dep_names.is_empty():
		_dep_cache_names()
	var tp := Defs.TILE_PX
	var n := 0
	for it: Array in g.items:
		var kind: int = it[0]
		if kind <= 0 or kind >= _dep_names.size():
			continue
		var e = _dep_tex.get(_dep_names[kind][Px.hash3(it[1], it[2], 7717 + kind) % IndustryDraw.DEPOSIT_VARIANTS])
		if e == null:
			continue
		var tl: Vector2 = Vector2(it[3] * tp + tp / 2, it[4] * tp + tp / 2) - e[1]
		var sz: Vector2 = e[2]
		var mod := IndustryDraw.SPENT if it[5] else Color.WHITE
		var cut := 0.0
		if it[6] > 0:
			cut = clampf(float(it[4] * tp + it[6]) - tl.y, 0.0, sz.y)
		if cut <= 0.0:
			g.draw_texture_rect(e[0], Rect2(tl, sz), false, mod)
		elif cut < sz.y:
			g.draw_texture_rect_region(e[0], Rect2(tl.x, tl.y + cut, sz.x, sz.y - cut), Rect2(0.0, cut, sz.x, sz.y - cut), mod)
		else:
			continue
		n += 1
	ground_draw_usec += Time.get_ticks_usec() - t0
	return n

## Sprite names by [kind][variant] exactly as IndustryDraw.deposit_sprite builds them, plus their ArtSet
## texture/origin/size (tests/test_s3b_chunks.gd checks the names against deposit_sprite).
func _dep_cache_names() -> void:
	if _art == null:
		_art = Art.get_set()
	_dep_names = []
	for kind in IndustryDraw.DEPOSIT_PREFIX.size():
		var names: Array = []
		for v in IndustryDraw.DEPOSIT_VARIANTS:
			var nm: String = IndustryDraw.DEPOSIT_PREFIX[kind] + str(v)
			names.append(nm)
			if kind > 0 and _art.has(nm):
				_dep_tex[nm] = [_art.tex(nm), Vector2(_art.origin(nm)), Vector2(_art.size(nm))]
		_dep_names.append(names)

## Draw callback of a road layer. Each tile: the paving (flagstones, _paving) inset ROAD_M px from sides
## with no road neighbour and out to the edge where one joins (a corner filled only when the diagonal is
## road too, so a 2x2 block is one paved square), at the tile's world position (mod COBBLE_PX) so stones
## run on across tiles, chunks and the E-W seam: 1..3 rects (top band, middle, bottom band; merged where
## they line up). Then ONE edge piece for the tile's neighbour shape (_edge_atlas; none when fully inside):
## worn rim, dirt shoulder and ragged fringe in the inset, rounded ends and corners, one of ROAD_VAR looks
## by tile hash. Paving and edges are one mipmapped texture (one batch; nothing re-drawn on zoom). Under a
## cliff the paving starts at its foot, in its shadow. Returns the tiles drawn.
func _draw_roads(g: Ground) -> int:
	var t0 := Time.get_ticks_usec()
	var tex := _road_texture()
	var lut := _road_slot
	var tp := Defs.TILE_PX
	var m := ROAD_M
	for it: Array in g.items:
		var ox: int = it[0] * tp
		var oy: int = it[1] * tp
		var cx := posmod(int(it[2]) * tp, COBBLE_PX)
		var cy := posmod(int(it[3]) * tp, COBBLE_PX)
		var mask: int = it[4]
		var clip: int = it[5]
		var x0 := 0 if mask & 8 else m             # middle band [x0, x1) x [ya, yb)
		var x1 := tp if mask & 2 else tp - m
		var ya := clip if clip > 0 else m
		var yb := tp - m
		if mask & 1:                               # top band, or the middle runs up to the edge
			var bx0 := 0 if mask & 136 == 136 else m
			var bx1 := tp if mask & 18 == 18 else tp - m
			if bx0 == x0 and bx1 == x1:
				ya = 0
			else:
				g.draw_texture_rect_region(tex, Rect2(ox + bx0, oy, bx1 - bx0, m), Rect2(cx + bx0, cy, bx1 - bx0, m))
		if mask & 4:                               # bottom band
			var bx0 := 0 if mask & 72 == 72 else m
			var bx1 := tp if mask & 34 == 34 else tp - m
			if bx0 == x0 and bx1 == x1:
				yb = tp
			else:
				g.draw_texture_rect_region(tex, Rect2(ox + bx0, oy + tp - m, bx1 - bx0, m), Rect2(cx + bx0, cy + tp - m, bx1 - bx0, m))
		g.draw_texture_rect_region(tex, Rect2(ox + x0, oy + ya, x1 - x0, yb - ya), Rect2(cx + x0, cy + ya, x1 - x0, yb - ya))
		var s := lut[mask]
		if s >= 0:
			var ay := COBBLE_PX + (Px.hash3(int(it[2]), int(it[3]), 9151) % ROAD_VAR * 6 + s / 8) * tp
			g.draw_texture_rect_region(tex, Rect2(ox, oy + clip, tp, tp - clip), Rect2(s % 8 * tp, ay + clip, tp, tp - clip))
		if clip > 0:                               # the cliff's shadow on the paving at its foot
			g.draw_rect(Rect2(ox + x0, oy + clip, x1 - x0, 2), P.SHADOW)
	ground_draw_usec += Time.get_ticks_usec() - t0
	road_draw_usec += Time.get_ticks_usec() - t0
	return g.items.size()

## The road texture, made at the first road draw (waits for the worker build if it is still running).
func _road_texture() -> ImageTexture:
	if _road_tex == null:
		if _road_task >= 0:
			WorkerThreadPool.wait_for_task_completion(_road_task)
			_road_task = -1
		_road_tex = ImageTexture.create_from_image(_road_img if _road_img != null else _road_image())
		_road_img = null
	if _road_slot.is_empty():
		_road_slot = _edge_slots()[0]
	return _road_tex

## Paving (COBBLE_PX square) with the edge atlas below it (ROAD_VAR blocks of 8x6 tile cells), one
## mipmapped RGBA image so a road layer draws from one texture. ~0.1 s, on a worker thread, once a run.
static func _road_image() -> Image:
	var tp := Defs.TILE_PX
	var n := COBBLE_PX
	var img := Image.create(n, n + ROAD_VAR * 6 * tp, false, Image.FORMAT_RGBA8)
	img.blit_rect(_paving(), Rect2i(0, 0, n, n), Vector2i.ZERO)
	img.fill_rect(Rect2i(0, n, n, ROAD_VAR * 6 * tp), Color(P.DIRT[2], 0.0))
	_edge_atlas(img, n)
	img.generate_mipmaps()
	return img

## The paving alone, mipmapped (tests).
static func _cobble_image() -> Image:
	var img := _paving()
	img.generate_mipmaps()
	return img

## The tileable flagstone paving (COBBLE_PX square): ROAD_STONES^2 stones on a jittered grid (Voronoi
## cells, the grid wrapped so it tiles), 1 px soft joints (MOUNTAIN[3]); each stone one of 3 close warm
## tones (warm grey 65 %, rose grey 25 %, beige) with a 1 px light rim on its top-left (low relief).
## Deterministic (fixed hashes). ~0.1 s (9 distance tests a pixel).
static func _paving() -> Image:
	var n := COBBLE_PX
	var k := ROAD_STONES
	var cs := float(n) / k
	var w := k + 2                                 # the grid's points plus a 1-cell wrapped apron
	var ptx := PackedFloat32Array()
	var pty := PackedFloat32Array()
	var ramp := PackedInt32Array()
	ptx.resize(w * w)
	pty.resize(w * w)
	ramp.resize(w * w)
	for j in w:
		for i in w:
			var id := posmod(j - 1, k) * k + posmod(i - 1, k)
			ptx[j * w + i] = (i - 0.5 + (Px.rand01(id, 0, 4411) - 0.5) * 0.6) * cs
			pty[j * w + i] = (j - 0.5 + (Px.rand01(id, 1, 4411) - 0.5) * 0.6) * cs
			var hv := Px.hash3(id, 2, 4411) % 100
			ramp[j * w + i] = 0 if hv < 65 else (2 if hv < 90 else 4)
	var cols: Array = [P.GRAVEL[3], P.CANVAS[2], P.MOUNTAIN[4], P.CANVAS[2], P.CANVAS[1], P.CANVAS[2], P.MOUNTAIN[3]]
	var tb := PackedByteArray()
	for c: Color in cols:
		tb.append_array(PackedByteArray([c.r8, c.g8, c.b8, 255]))
	var data := PackedByteArray()
	data.resize(n * n * 4)
	var o := 0
	for y in n:
		var fy := y + 0.5
		var cj := int(fy / cs) + 1
		for x in n:
			var fx := x + 0.5
			var ci := int(fx / cs) + 1
			var d1 := 1e9
			var d2 := 1e9
			var b := 0
			for jj in range(cj - 1, cj + 2):
				for ii in range(jj * w + ci - 1, jj * w + ci + 2):
					var dx := ptx[ii] - fx
					var dy := pty[ii] - fy
					var dd := dx * dx + dy * dy
					if dd < d1:
						d2 = d1
						d1 = dd
						b = ii
					elif dd < d2:
						d2 = dd
			var e := sqrt(d2) - sqrt(d1)
			var t := 6                             # joint
			if e >= 1.0:
				t = ramp[b]
				if e < 2.4 and ptx[b] - fx + pty[b] - fy > 1.5:   # the stone's top-left rim
					t += 1
			t *= 4
			data[o] = tb[t]
			data[o + 1] = tb[t + 1]
			data[o + 2] = tb[t + 2]
			data[o + 3] = 255
			o += 4
	return Image.create_from_data(n, n, false, Image.FORMAT_RGBA8, data)

## Edge atlas slots: each tile quadrant takes one of 5 shapes from its two side neighbours and the
## diagonal between them (_qcase); a neighbour mask's 4 quadrant shapes = one slot (46 of them, the
## fully inside one has none). Returns [PackedInt32Array mask -> slot or -1, Array of [nw, ne, se, sw]].
static func _edge_slots() -> Array:
	var lut := PackedInt32Array()
	lut.resize(256)
	var combos: Array = []
	var seen := {}
	for mask in 256:
		var n := mask & 1 != 0
		var e := mask & 2 != 0
		var s := mask & 4 != 0
		var w := mask & 8 != 0
		var c := [_qcase(n, w, mask & 128 != 0), _qcase(n, e, mask & 16 != 0), _qcase(s, e, mask & 32 != 0),
			_qcase(s, w, mask & 64 != 0)]
		var key: int = c[0] + 5 * c[1] + 25 * c[2] + 125 * c[3]
		if key == 624:
			lut[mask] = -1
			continue
		if not seen.has(key):
			seen[key] = combos.size()
			combos.append(c)
		lut[mask] = seen[key]
	return [lut, combos]

## Quadrant shape from its N/S neighbour `v`, W/E neighbour `h` and the diagonal `d`: 0 open corner
## (rounded), 1 edge on the W/E side, 2 edge on the N/S side, 3 inner corner, 4 inside.
static func _qcase(v: bool, h: bool, d: bool) -> int:
	if not v:
		return 2 if h else 0
	if not h:
		return 1
	return 4 if d else 3

## Writes the edge pieces into `img` from row `top`: per variant, 8x6 tile cells (slot order), each the
## 4 quadrant pieces of its shape (_edge_piece), inside quadrants left clear.
static func _edge_atlas(img: Image, top: int) -> void:
	var tp := Defs.TILE_PX
	var h := tp / 2
	var combos: Array = _edge_slots()[1]
	for v in ROAD_VAR:
		var pieces := {}
		for q in 4:
			for c in 4:
				pieces[q * 5 + c] = _edge_piece(q, c, v)
		for s in combos.size():
			var cq: Array = combos[s]
			var ax := s % 8 * tp
			var ay := top + (v * 6 + s / 8) * tp
			for q in 4:
				if cq[q] < 4:
					img.blit_rect(pieces[q * 5 + cq[q]], Rect2i(0, 0, h, h), Vector2i(ax + (h if q == 1 or q == 2 else 0), ay + (h if q >= 2 else 0)))

## One 16x16 quadrant piece (q 0 NW, 1 NE, 2 SE, 3 SW; shape c; variant v), by the signed distance to
## the paving's edge (_edge_d in the NW frame, + inside): a ragged see-through dirt fringe and a dirt
## shoulder outside it, a worn rim on it (DIRT[1] on the top/left rims, which face away from the light,
## DIRT[2] on the others), and the first stones inside, shaded on the top/left, a few worn to dirt. Paved
## pixels outside the rounded edge are covered opaque. Ragged bits are 2x2 clumps.
static func _edge_piece(q: int, c: int, v: int) -> Image:
	var tp := Defs.TILE_PX
	var h := tp / 2
	var m := ROAD_M
	var fx := q == 1 or q == 2
	var fy := q >= 2
	var d := P.DIRT
	var im := Image.create(h, h, false, Image.FORMAT_RGBA8)
	im.fill(Color(d[2], 0.0))
	for py in h:
		for px in h:
			var x := px + (h if fx else 0)
			var y := py + (h if fy else 0)
			var lx := tp - 1 - x if fx else x
			var ly := tp - 1 - y if fy else y
			var e := _edge_d(lx + 0.5, ly + 0.5, c)
			var paved := (lx >= m and ly >= m) if c == 0 else (lx >= m if c == 1 else (ly >= m if c == 2 else (lx >= m or ly >= m)))
			if not paved:
				e = minf(e, -0.6)
			var gx := _edge_d(lx + 1.5, ly + 0.5, c) - _edge_d(lx - 0.5, ly + 0.5, c)
			var gy := _edge_d(lx + 0.5, ly + 1.5, c) - _edge_d(lx + 0.5, ly - 0.5, c)
			var shade := (-gx if fx else gx) + (-gy if fy else gy) > 0.5   # the paving lies right/below: a top/left rim
			var r := Px.rand01(x >> 1, y >> 1, 7301 + 31 * v + 7 * c)
			var ee := e + (r - 0.5) * 1.8              # ragged outer bands (2x2 clumps)
			var col := Color(d[2], 0.0)
			if e < -0.5 and paved:
				col = d[2]
			elif e < -0.5:
				if ee < -3.0:
					pass
				elif ee < -2.0:
					col = Color(d[2], 0.45)
				else:
					col = Color(d[3], 0.8) if Px.rand01(x, y, 7302 + v) > 0.85 else Color(d[2], 0.7)
			elif e < 0.5:
				col = d[2] if shade else d[3]
			elif e < 1.5:
				if r < 0.12:
					col = d[2]
				elif shade:
					col = P.SHADOW
			else:
				continue
			im.set_pixel(px, py, col)
	return im

## Signed distance (px, + inside) from a pixel centre to the paving's edge in a NW quadrant of shape c:
## 0 corner rounded by ROAD_R, 1/2 straight edge ROAD_M in from the W/N side, 3 inner corner (a quarter
## circle of radius ROAD_M round the tile corner, so it meets the neighbours' straight edges), 4 inside.
static func _edge_d(px: float, py: float, c: int) -> float:
	var m := float(ROAD_M)
	if c == 1:
		return px - m
	if c == 2:
		return py - m
	if c == 3:
		return sqrt(px * px + py * py) - m
	if c == 0:
		var qx := m + ROAD_R - px
		var qy := m + ROAD_R - py
		if qx > 0.0 and qy > 0.0:
			return ROAD_R - sqrt(qx * qx + qy * qy)
		return minf(px - m, py - m)
	return 99.0

## One retained ground canvas item of a chunk (deposits or roads). Its draw list is recorded only on
## queue_redraw: items changed, road LOD changed, or Godot re-showing it (pooled sprite back in view).
class Ground extends Node2D:
	var r                        # the ChunkRenderer
	var road := false
	var items: Array = []        # what is drawn now (compared to skip redraws)
	var drawn := 0               # tiles drawn by the last _draw (tests)
	var draws := 0               # _draw calls (tests)
	var queued := 0              # re-records requested by the renderer (tests: a frame loop can't run inside one)
	var dep_ids: Array = []      # deposits with tiles in this chunk
	var dep_keys: Array = []     # their tile keys in this chunk
	var blocked_hits := 0        # how many of those were under a footprint at the last look
	var fog_hits := 0            # MP fog: of those, how many were drawn anyway (a footprint on land I have not explored)

	func _draw() -> void:
		draws += 1
		r.ground_redraws += 1
		drawn = r._draw_roads(self) if road else r._draw_deposits(self)
