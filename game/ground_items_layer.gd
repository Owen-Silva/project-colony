extends Node2D
## Things lying on the ground and the loads people carry (DESIGN "Hauling (real carrying)", lane hauling-view).
## VIEW ONLY: reads sim.colony.ground (sim/hauling.gd) and the colonists, never writes game state. Multiplayer:
## this layer draws MY colony's ground + carriers and keeps one child helper layer per other player (see `pid`).
##
## Piles (felled trunks, log piles, stone / ore / coal heaps; sprites from game/art/haul_art.gd):
##  - per chunk that holds piles: one flat CanvasItem in THIS node (under the y-sorted world: pile shadows) +
##    one y-sorted Node2D in main's `ysort` holding one CanvasItem per tile row with piles (row foot line, like
##    game/object_layer.gd), so colonists walk in front of / behind a pile. A felled trunk is cut into
##    tile-row slices, each sorted with its own row, so a tree lying N-S sorts right along its length.
##  - each CanvasItem records its atlas draws once; a chunk is rebuilt only when the sim reports it changed
##    (`ground.drain_dirty()`, this layer is its only drainer) AND its piles look different (reservations
##    bump the version but change nothing on screen).
##  - chunk keys are UNWRAPPED (ucx may be < 0 or >= WORLD_WIDTH_CHUNKS; piles come from the wrapped chunk)
##    and positioned against the chunk renderer's floating origin: the x = 0 seam draws on both sides.
##    Only chunks in view (+ margin) are live; the rest go back to pools.
## Carriers (colonists with a heavy load, or pushing a hand cart): one pooled y-sorted node each, placed on the
## colonist's own sprite every frame (exact interpolated position, facing and walk-bob), just in front of it
## and of colony_view's goods icon. Logs: a bundle stacked on the log the carry pose already holds (grows
## with the load); stone / ore / coal / cut stone / iron: a board of goods covering that log; carts: the cart
## in front of the walker with its cargo (by fill level). Overhead loads show only in the carry pose.
## Cost: nothing allocates per frame. With nothing on the ground and nobody carrying, _process is an early
## return (the colonists are scanned once per sim tick, ~30 Hz, to notice new carriers).

const Defs = preload("res://sim/defs.gd")
const Hauling = preload("res://sim/hauling.gd")
const Art = preload("res://game/art/art.gd")
const Px = preload("res://game/art/px.gd")
const MeView = preload("res://game/me_view.gd")
const R = Defs.Res
const TPX := Defs.TILE_PX
const CHUNK_PX := Defs.CHUNK_SIZE * Defs.TILE_PX
const WWC := Defs.WORLD_WIDTH_CHUNKS
const ROW_FOOT := 26                 # px below a tile row's top where its things stand (object_layer.ROW_FOOT)
const VIEW_MARGIN := 112.0           # px: a felled tree reaches ~80 px from its tile; tall piles ~30 px up
const SLICE_DY := 3                  # trunk slices: a lying trunk's pixels sit ~3 px above their ground line
const HEAVY := [R.LOGS, R.STONE, R.IRON_ORE, R.COAL, R.CUT_STONE, R.IRON]   # drawn as a load (others: icon only)
const LOAD_ID := {R.LOGS: "logs", R.STONE: "stone", R.IRON_ORE: "ore", R.COAL: "coal", R.CUT_STONE: "cut_stone", R.IRON: "iron"}
const ROCK_ID := {R.STONE: "stone", R.IRON_ORE: "ore", R.COAL: "coal"}
const TRUNK_SRC := [0, 1, 2, 1, 0, 7, 6, 7]    # fall dir -> drawn dir (3 SW, 4 W, 5 NW = 1, 0, 7 flipped)
const TRUNK_FLIP := [false, false, false, true, true, true, false, false]
## Cut end of a felled tree from its tile's foot point (it lies right beside the stump, toward the fall).
const TRUNK_OFF := [Vector2(8, 0), Vector2(6, 3), Vector2(0, 5), Vector2(-6, 3), Vector2(-8, 0), Vector2(-6, -4),
	Vector2(0, -6), Vector2(6, -4)]
## Fall dir -> the trunk shadow along the drawn pose (_pose lies every tree E, S, W or N: diagonals go E / W).
const LIE_SHADOW := [0, 0, 2, 4, 4, 4, 6, 0]
const CART_SORT := 0.75             # carriers sort just in front of their colonist (0) and its goods icon (0.5)

class Draws extends Node2D:
	## One recorded batch of atlas draws: [src Rect2, dst Rect2] pairs. Mirrored things use a node with
	## scale.x = -1 (a negative-width dst rect flips the texture but does NOT move the rect: it drew offset).
	var tex: Texture2D
	var items: Array = []
	## A third entry is a Transform2D (a biome tree lying in break_fx's last fall pose, see _posed).
	func _draw() -> void:
		for it in items:
			if it.size() > 2:
				draw_set_transform_matrix(it[2])
				draw_texture_rect_region(tex, it[1], it[0])
				draw_set_transform_matrix(Transform2D.IDENTITY)
			else:
				draw_texture_rect_region(tex, it[1], it[0])

var main                              # game/main.gd
var ysort: Node2D
var art
var atlas: Texture2D
## breakfx hand-over: when valid, called with a trunk pile's tile (Vector2i); true = a fall animation still owns
## that tile, so the static trunk waits (see the HOOK breakfx line in main.gd and refresh_tile()).
var hide_trunk := Callable()
var view_px := Vector2.ZERO           # tests: view size in world px instead of the viewport's (headless is 64x64)
## MP-VIEW: `me` = my pid (pushed by main). `pid` -1 = the main layer (draws MY colony's ground: me); >= 0 = a helper
## layer (a child of the main layer, MP only) bound to another player's colony. Every Hauling ground keeps exactly
## one drainer: the main layer takes me's, each helper one other pid's. One player: no helper ever exists.
var me := 0
var pid := -1
var _helpers: Array = []              # MP only: child helper layers, one per other pid
var _hp_n := -1                       # players.size() the helper pids were assigned for
var _hp_me := -1                      # me the helper pids were assigned for
## PvP fog (helpers only, i.e. a rival's ground): piles draw only on tiles I have explored, carried loads only in my
## live vision. A chunk that hid a pile is re-built when my explore grows (at most every FOG_FRAMES frames).
const FOG_FRAMES := 15
var _fog_ex = null                    # my Explore last seen (identity change = re-check every live chunk)
var _fog_ver := -1                    # its version at the last fogged-chunk re-check
var _fog_wait := 0

var _ground = null                    # the sim's Hauling (identity changes on new game / load)
var _ver := -1                        # ground.version last synced
var _range := Rect2i()                # unwrapped chunk range last synced
var _origin := Vector2.INF            # floating origin last synced
var _live := {}                       # Vector2i(ucx, cy) -> {"wk", "flat": Draws, "rows": Node2D, "sig", "draws"}
var _pool_flat: Array = []
var _pool_rows: Array = []
var _pool_items: Array = []           # row Draws (out of the tree while pooled)
var _rec := {}                        # sprite name -> [src Rect2, origin Vector2] (empty Array = missing)
var _tick := -1
var _car := {}                        # agent id -> carrier entry (see _scan_carriers)
var _pool_car: Array = []
var _seen := {}
var _hb: Array = [-1, 0, 1, -1, 0, 1] # characters.gd WALK_HB: the carry pose's log bob per frame
# counters (tests, bench)
var builds := 0                       # chunk (re)builds since setup
var syncs := 0                        # pile sync passes (view / ground changes)
var scans := 0                        # carrier scans (one per sim tick)
var worst_build_ms := 0.0

## main: game/main.gd after its world layers exist. Adds this node just below main.ysort, above the flat decor
## layers (pile shadows under every y-sorted thing); pile rows and carriers go into main.ysort.
func setup(m) -> void:
	main = m
	ysort = m.ysort
	art = Art.get_set()
	atlas = art.atlas
	var consts: Dictionary = load("res://game/art/recipes/characters.gd").get_script_constant_map()
	if consts.has("WALK_HB"):
		_hb = consts["WALK_HB"]
	m.world_root.add_child(self)
	m.world_root.move_child(self, m.ysort.get_index())   # just under the y-sorted world (the civ layer keeps objects + 1)

func _r(name: String) -> Array:
	var r = _rec.get(name)
	if r == null:
		r = [Rect2(art.regions[name]), Vector2(art.origin(name))] if art.regions.has(name) else []
		_rec[name] = r
	return r

## Redraw the chunk holding this tile (breakfx: a fall finished, show the static trunk now).
func refresh_tile(tile: Vector2i) -> void:
	for h in _helpers:
		h.refresh_tile(tile)
	_ver = -1
	for k in _live:
		var e: Dictionary = _live[k]
		if int(e.wk) == Hauling.ckey(Defs.tkey(tile.x, tile.y)):
			e.sig = -1

func live_count() -> int:
	return _live.size()

func carrier_count() -> int:
	return _car.size()

## Draw records of live chunks (shadows + pile rows), for tests and the bench.
func draw_count() -> int:
	var n := 0
	for k in _live:
		n += int(_live[k].draws)
	return n

## Unwrapped chunk keys currently drawn.
func live_keys() -> Array:
	return _live.keys()

func chunk_node(k: Vector2i) -> Node2D:
	return _live[k].rows if _live.has(k) else null

# --- Frame -----------------------------------------------------------------------------------------------

func _process(_delta: float) -> void:
	if main == null or main.sim == null or ysort == null:
		return
	var sim = main.sim
	if pid < 0:
		if not _helpers.is_empty() or MeView.is_mp(sim):
			_sync_helpers(sim)
	elif pid >= sim.players.size() or not MeView.is_mp(sim):
		if _ground != null:
			_reset(null)                               # (helper with no colony: draw nothing)
		return
	var gc = _col(sim)
	if gc == null:
		if _ground != null:
			_reset(null)                               # no colony here: no piles and no carriers of its own
		return
	var g = gc.ground
	if g != _ground:
		_reset(g)
	var tick: int = sim.tick
	if g.piles == 0 and _live.is_empty() and tick == _tick and _car.is_empty():
		return                                         # nothing on the ground, nobody carrying: zero work
	if not main.world_root.visible:
		return                                         # title / map view: catch up when the world shows again
	if g.piles > 0 or not _live.is_empty():
		_update_piles(g)
	if tick != _tick:
		_tick = tick
		_scan_carriers(sim)
	if not _car.is_empty():
		_place_carriers()

## The colony this layer draws: the sim's (= player 0's) with one player, as always; else me's (main layer) or the
## helper's pid's.
func _col(sim):
	if pid < 0 and not MeView.is_mp(sim):
		return sim.colony
	return MeView.colony(sim, me if pid < 0 else pid)

## MP only (main layer): one helper per other player, pids reassigned when the player count or me changes (an
## int compare per frame otherwise). A helper whose pid changes sees a new ground and resets itself.
func _sync_helpers(sim) -> void:
	var n: int = sim.players.size() if MeView.is_mp(sim) else 1
	if n == _hp_n and me == _hp_me:
		for h in _helpers:
			if h.view_px != view_px:
				h.view_px = view_px
		return
	_hp_n = n
	_hp_me = me
	var mine := me if me >= 0 and me < n else 0          # MeView.colony's fallback: never two drainers of one ground
	var need := n - 1
	while _helpers.size() < need:
		var h = get_script().new()
		h.main = main
		h.ysort = ysort
		h.art = art
		h.atlas = atlas
		h._hb = _hb
		h._rec = _rec                                 # same art: share the sprite record cache
		add_child(h)                                  # this layer sits at (0, 0): the helper's chunk shadows line up
		_helpers.append(h)
	var j := 0
	for p in n:
		if p == mine or j >= need:
			continue
		_helpers[j].pid = p
		j += 1
	for i in range(j, _helpers.size()):
		_helpers[i].pid = 1 << 20                     # out of range: draws nothing (releases its draws)
	for h in _helpers:
		h.me = me
		h.view_px = view_px
		h.hide_trunk = hide_trunk

func _reset(g) -> void:
	for k in _live.keys():
		_release(k)
	for id in _car.keys():
		_free_carrier(id)
	_ground = g
	_ver = -1
	_range = Rect2i()
	_tick = -1
	if g != null:
		g.drain_dirty()                                # a fresh ground: everything in view is built anyway

func _update_piles(g) -> void:
	var cs = main.chunks
	var o := Vector2(cs.origin_x, cs.origin_y)
	var cam: Vector2 = main.camera.position
	var cx: float = o.x + cam.x
	var cy: float = o.y + cam.y
	var half: Vector2 = (view_px if view_px != Vector2.ZERO else get_viewport_rect().size / float(main.zoom)) * 0.5
	var x0 := floori((cx - half.x - VIEW_MARGIN) / CHUNK_PX)
	var x1 := floori((cx + half.x + VIEW_MARGIN) / CHUNK_PX)
	var y0 := maxi(floori((cy - half.y - VIEW_MARGIN) / CHUNK_PX), 0)
	var y1 := mini(floori((cy + half.y + VIEW_MARGIN) / CHUNK_PX), Defs.WORLD_HEIGHT_CHUNKS - 1)
	var rng := Rect2i(x0, y0, x1 - x0 + 1, y1 - y0 + 1)
	if o != _origin:
		_origin = o
		for k in _live:
			_place(k)
	if pid >= 0:
		_fog_step()
	if rng == _range and g.version == _ver:
		return
	syncs += 1
	var dirty: Array = g.drain_dirty() if g.version != _ver else []
	_ver = g.version
	_range = rng
	# drop chunks that left the view or lost their piles
	for k: Vector2i in _live.keys():
		if k.x < x0 or k.x > x1 or k.y < y0 or k.y > y1 or not g.chunks.has(int(_live[k].wk)):
			_release(k)
	var dset := {}
	for d in dirty:
		dset[d] = true
	for ccy in range(y0, y1 + 1):
		for ucx in range(x0, x1 + 1):
			var wk: int = ccy * WWC + posmod(ucx, WWC)
			if not g.chunks.has(wk):
				continue
			var k := Vector2i(ucx, ccy)
			if not _live.has(k) or dset.has(wk) or int(_live[k].sig) < 0:
				_build(k, wk, g)

## Helper layers (a rival's ground): when my explore object changes, re-build every live chunk; when it grows, re-build
## the chunks that hid a pile (sig -1 + a range reset makes _update_piles visit them). No allocation.
func _fog_step() -> void:
	var ex = MeView.explore(main.sim, me)
	if ex != _fog_ex:
		_fog_ex = ex
		_fog_ver = ex.version if ex != null else -1
		_fog_wait = FOG_FRAMES
		for k in _live:
			_live[k].sig = -1
		_range = Rect2i()
		return
	if ex == null:
		return
	if _fog_wait > 0:
		_fog_wait -= 1
		return
	if ex.version == _fog_ver:
		return
	_fog_ver = ex.version
	_fog_wait = FOG_FRAMES
	for k in _live:
		var e: Dictionary = _live[k]
		if e.get("fog", false):
			e.sig = -1
			_range = Rect2i()

func _chunk_pos(k: Vector2i) -> Vector2:
	return Vector2(k.x * CHUNK_PX, k.y * CHUNK_PX) - _origin

func _place(k: Vector2i) -> void:
	var e: Dictionary = _live[k]
	var p := _chunk_pos(k)
	e.flat.position = p
	e.rows.position = p

## What a chunk's piles look like (tile, kind, units, fall dir): equal = no redraw.
static func _signature(piles: Dictionary) -> int:
	var s := 17
	for tk in piles:
		var p: Array = piles[tk]
		s = (s * 31 + int(tk)) & 0x3fffffffffff
		s = (s * 31 + int(p[Hauling.K]) * 4096 + int(p[Hauling.N]) * 8 + int(p[Hauling.DIR])) & 0x3fffffffffff
	return s

## (Re)record chunk k's draws from the wrapped chunk wk's piles.
func _build(k: Vector2i, wk: int, g) -> void:
	var piles: Dictionary = g.piles_in_chunk(wk)
	var sig := _signature(piles)
	var e: Dictionary = _live.get(k, {})
	if not e.is_empty() and int(e.sig) == sig:
		return
	var t0 := Time.get_ticks_usec()
	if e.is_empty():
		e = {"wk": wk, "flat": _take_flat(), "rows": _take_rows(), "sig": -1, "draws": 0}
		_live[k] = e
		_place(k)
	else:
		_clear_rows(e)
	var wx0 := posmod(k.x, WWC) * Defs.CHUNK_SIZE
	var wy0 := k.y * Defs.CHUNK_SIZE
	var rows := {}                                     # row -> draws; Vector2i(row, foot x) -> mirrored draws
	var flat: Array = []
	var fogged := false
	for tk in piles:
		if pid >= 0 and _fog_ex != null:               # PvP fog: a rival's pile only on a tile I have explored
			var ft := Defs.key_tile(int(tk))
			if not MeView.sees_built(_fog_ex, ft.x, ft.y):
				fogged = true
				continue
		_pile_draws(int(tk), piles[tk], wx0, wy0, rows, flat)
	if pid >= 0 and (fogged or e.has("fog")):
		e.fog = fogged
	var n := flat.size()
	var flat_node: Draws = e.flat
	flat_node.items = flat
	flat_node.queue_redraw()
	var holder: Node2D = e.rows
	for key in rows:
		var it: Draws = _pool_items.pop_back() if not _pool_items.is_empty() else null
		if it == null:
			it = Draws.new()
			it.tex = atlas
		if key is Vector2i:                            # mirrored (a trunk falling W / SW / NW): flip about its foot
			it.position = Vector2(key.y, key.x * TPX + ROW_FOOT)
			it.scale = Vector2(-1, 1)
		else:
			it.position = Vector2(0, int(key) * TPX + ROW_FOOT)
			it.scale = Vector2.ONE
		it.items = rows[key]
		n += it.items.size()
		holder.add_child(it)
		it.queue_redraw()
	e.sig = sig
	e.draws = n
	builds += 1
	worst_build_ms = maxf(worst_build_ms, (Time.get_ticks_usec() - t0) / 1000.0)

## One pile's draws: its shadow into `flat` (chunk px), the sprite into its row (row-foot px).
func _pile_draws(tk: int, p: Array, wx0: int, wy0: int, rows: Dictionary, flat: Array) -> void:
	var t := Defs.key_tile(tk)
	var lx := t.x - wx0
	var ly := t.y - wy0
	var kind: int = p[Hauling.K]
	var n: int = p[Hauling.N]
	var h := Px.hash3(t.x, t.y, 99)                    # object_layer's tree hash: the trunk matches its tree
	var foot := Vector2(lx * TPX + 16, ly * TPX + ROW_FOOT)
	# a fall animation still owns this tile (main.gd HOOK breakfx): nothing of the felled tree shows until it lands,
	# neither the trunk nor the logs a fast game may already have cut it into
	if (kind == Hauling.TRUNK or kind == R.LOGS) and hide_trunk.is_valid() and hide_trunk.call(t):
		return
	if kind == Hauling.TRUNK:
		var d: int = clampi(p[Hauling.DIR], 0, 7)
		# every tree lies as ITSELF (its standing sprite in break_fx's last fall pose), so the fall hands over without a
		# pop in shape, size or colour; its shadow runs from the stump along the trunk (break_fx draws the same one
		# fading in while it falls)
		var ol = main.get("objects") if main != null else null
		var sp: Array = ol.object_sprite(t.x, t.y, Defs.Terrain.FOREST) if ol != null else []
		if not sp.is_empty():
			var tf: Vector2 = Vector2(lx * TPX, ly * TPX) + sp[1]
			_put(flat, _r("haul/trunk_shadow/%d" % LIE_SHADOW[d]), tf)
			_posed(rows, _r(sp[0]), tf, _pose(d, sp[2]))
			return
		# no object layer (tests): the crafted trunk beside the stump
		_put(flat, _r("haul/trunk_shadow/%d" % d), foot + TRUNK_OFF[d])
		foot += TRUNK_OFF[d]
		_sliced(rows, _r("haul/trunk/%d/%d" % [(h % 6) % 3, TRUNK_SRC[d]]), foot, TRUNK_FLIP[d])
		return
	var name: String
	if kind == R.LOGS:
		name = "haul/logs/%d" % clampi(n, 1, 15)
	elif ROCK_ID.has(kind):
		name = "haul/%s/%d" % [ROCK_ID[kind], _bucket(n)]
		foot.x += (h % 5) - 2
	else:
		return
	_put(flat, _r(name + ".shadow"), foot)
	var rec := _r(name)
	if rec.is_empty():
		return
	if not rows.has(ly):
		rows[ly] = []
	_put(rows[ly], rec, foot - Vector2(0, ly * TPX + ROW_FOOT))

## Units -> rock heap size (1, 2-3, 4-6, 7-10, 11-15).
static func _bucket(n: int) -> int:
	if n <= 1:
		return 0
	if n <= 3:
		return 1
	if n <= 6:
		return 2
	if n <= 10:
		return 3
	return 4

## Cart cargo fill level (1-5, 6-10, 11-15).
static func _cart_lvl(n: int) -> int:
	return 0 if n <= 5 else (1 if n <= 10 else 2)

static func _put(out: Array, rec: Array, foot: Vector2) -> void:
	if rec.is_empty():
		return
	var src: Rect2 = rec[0]
	var o: Vector2 = rec[1]
	out.append([src, Rect2(foot - o, src.size)])

## A lying trunk cut into tile-row bands, each drawn in that row (sorted along its length). Mirrored trunks go
## into their own row nodes keyed Vector2i(row, foot x), drawn relative to the foot (the node flips them).
static func _sliced(rows: Dictionary, rec: Array, foot: Vector2, flip: bool) -> void:
	if rec.is_empty():
		return
	var src: Rect2 = rec[0]
	var o: Vector2 = rec[1]
	var top := foot.y - o.y
	var bottom := top + src.size.y
	var x := -o.x if flip else foot.x - o.x
	var w := src.size.x
	var y := top
	while y < bottom:
		var r := floori((y - ROW_FOOT - SLICE_DY) / TPX) + 1
		var y2 := minf(float(r * TPX + ROW_FOOT + SLICE_DY), bottom)
		var row_y := float(r * TPX + ROW_FOOT)
		var key = Vector2i(r, int(foot.x)) if flip else r
		if not rows.has(key):
			rows[key] = []
		rows[key].append([Rect2(src.position.x, src.position.y + (y - top), src.size.x, y2 - y), Rect2(x, y - row_y, w, y2 - y)])
		y = y2

## break_fx's last fall pose for a trunk that fell toward Hauling dir d (its modes: sideways for E / W and the
## diagonals = turned 90 degrees about the foot, N = squashed to half height, S = flipped down at half height),
## after the standing sprite's own flip. Exact axis maps (no cos(PI / 2) fuzz): pixel art stays crisp.
static func _pose(d: int, flip: bool) -> Transform2D:
	var fx := -1.0 if flip else 1.0
	match d:
		2:
			return Transform2D(Vector2(fx, 0.0), Vector2(0.0, -0.5), Vector2.ZERO)
		6:
			return Transform2D(Vector2(fx, 0.0), Vector2(0.0, 0.5), Vector2.ZERO)
		3, 4, 5:
			return Transform2D(Vector2(0.0, -fx), Vector2(1.0, 0.0), Vector2.ZERO)
	return Transform2D(Vector2(0.0, fx), Vector2(-1.0, 0.0), Vector2.ZERO)

## A felled biome tree: its standing sprite `rec` (foot at `foot`, chunk px) through `lin` (_pose), cut into the
## same tile-row bands as _sliced. lin maps axes to axes, so each band is one sprite strip drawn with that transform.
static func _posed(rows: Dictionary, rec: Array, foot: Vector2, lin: Transform2D) -> void:
	if rec.is_empty():
		return
	var src: Rect2 = rec[0]
	var o: Vector2 = rec[1]
	var loc := Rect2(-o, src.size)                    # sprite px, foot at (0, 0)
	var box := lin * loc                              # foot-relative bounds of the posed sprite
	var inv := lin.affine_inverse()
	var y := foot.y + box.position.y
	var bottom := foot.y + box.end.y
	while y < bottom:
		var r := floori((y - ROW_FOOT - SLICE_DY) / TPX) + 1
		var y2 := minf(float(r * TPX + ROW_FOOT + SLICE_DY), bottom)
		var part := (inv * Rect2(box.position.x, y - foot.y, box.size.x, y2 - y)).intersection(loc)
		if part.has_area():
			var xf := lin
			xf.origin = foot - Vector2(0.0, r * TPX + ROW_FOOT)
			if not rows.has(r):
				rows[r] = []
			rows[r].append([Rect2(src.position + part.position + o, part.size), part, xf])
		y = y2

# --- Pools ---------------------------------------------------------------------------------------------

func _take_flat() -> Draws:
	var d: Draws = _pool_flat.pop_back() if not _pool_flat.is_empty() else null
	if d == null:
		d = Draws.new()
		d.tex = atlas
		add_child(d)
	d.visible = true
	return d

func _take_rows() -> Node2D:
	var r: Node2D = _pool_rows.pop_back() if not _pool_rows.is_empty() else null
	if r == null:
		r = Node2D.new()
		r.y_sort_enabled = true
		ysort.add_child(r)
	r.visible = true
	return r

func _clear_rows(e: Dictionary) -> void:
	var holder: Node2D = e.rows
	for c in holder.get_children():
		(c as Draws).items = []
		holder.remove_child(c)
		_pool_items.append(c)

func _release(k: Vector2i) -> void:
	var e: Dictionary = _live[k]
	_live.erase(k)
	_clear_rows(e)
	var f: Draws = e.flat
	f.items = []
	f.queue_redraw()
	f.visible = false
	_pool_flat.append(f)
	e.rows.visible = false
	_pool_rows.append(e.rows)

## Pooled row items are out of the tree: free them with the layer.
func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE:
		for it in _pool_items:
			if is_instance_valid(it):
				it.free()
		_pool_items.clear()

# --- Carriers ------------------------------------------------------------------------------------------

## Once per sim tick: who carries a heavy load or pushes a cart, and what their load looks like.
func _scan_carriers(sim) -> void:
	scans += 1
	_seen.clear()
	var ags = main.colony_view.get("_ags") if main.colony_view != null else null
	var ex = MeView.explore(sim, me) if pid >= 0 else null   # PvP fog (helper = a rival): loads only in my vision
	for a in _col(sim).agents:
		if a.inside:
			continue
		if ex != null and not MeView.sees_live(ex, a.x / Defs.SUB, a.y / Defs.SUB):
			continue
		var t = a.task
		var cart: bool = t is Dictionary and t.get("cart", false) and t.get("k", "") == "haul"
		var r: int = a.carry
		var amt: int = a.amt
		var heavy := r >= 0 and amt > 0 and LOAD_ID.has(r)
		if a.down or not (cart or heavy) or (not cart and r == R.LOGS and amt < 2):
			continue                                   # one log: the carry pose already shows it
		_seen[a.id] = true
		var sig := (1 << 20 if cart else 0) + (r + 1) * 1024 + mini(amt, 1000)
		var e: Dictionary = _car.get(a.id, {})
		if e.is_empty():
			e = _take_carrier()
			_car[a.id] = e
		e.a = a
		e.n = ags[a.id].n if ags is Dictionary and ags.has(a.id) else null
		if int(e.sig) != sig:
			e.sig = sig
			e.cart = cart
			e.recs = _load_recs(cart, r, amt)
			e.force = true                             # re-record at the next placement
	for id in _car.keys():
		if not _seen.has(id):
			_free_carrier(id)

## Sprite records for a load: [shadow, body, cargo] for a cart, [load] overhead.
func _load_recs(cart: bool, r: int, amt: int) -> Array:
	if cart:
		var out := [_r("haul/cart.shadow"), _r("haul/cart")]
		if r >= 0 and amt > 0 and LOAD_ID.has(r):
			out.append(_r("haul/cart/%s/%d" % [LOAD_ID[r], _cart_lvl(amt)]))
		return out
	if r == R.LOGS:
		return [_r("haul/carry/logs/%d" % clampi(amt, 2, 5))]
	return [_r("haul/carry/%s/%d" % [LOAD_ID[r], clampi(amt, 1, 5)])]

func _place_carriers() -> void:
	var cv = main.colony_view
	for id in _car:
		var e: Dictionary = _car[id]
		var n = e.n   # untyped: a typed assign of a freed sprite errors before is_instance_valid can run (paused sim)
		var p: Vector2
		var left := false
		var over := true
		var bob := 0
		if n != null and is_instance_valid(n):
			if not n.visible:
				e.item.visible = false
				continue
			p = n.position
			left = n.flip_h
			if not e.cart:
				over = n.animation == &"carry"         # standing still (idle / chop pose): no load overhead
				bob = int(_hb[n.frame % _hb.size()]) if over else 0
		else:
			p = cv._lerp_pos(e.a).round()
		var item: Node2D = e.item
		if item.visible != over:
			item.visible = over
		if not over:
			continue
		var ip := p + Vector2(0, CART_SORT)
		if item.position != ip:
			item.position = ip
		var inner: Draws = e.inner
		var bp := Vector2(0, bob - CART_SORT)
		if inner.position != bp:
			inner.position = bp
		if left != e.flip:
			e.flip = left
			inner.scale = Vector2(-1, 1) if left else Vector2.ONE
		if e.force:
			e.force = false
			var draws: Array = []
			for rec in e.recs:
				_put(draws, rec, Vector2.ZERO)
			inner.items = draws
			inner.queue_redraw()

func _take_carrier() -> Dictionary:
	var e: Dictionary = _pool_car.pop_back() if not _pool_car.is_empty() else {}
	if e.is_empty():
		var item := Node2D.new()
		var inner := Draws.new()
		inner.tex = atlas
		item.add_child(inner)
		ysort.add_child(item)
		e = {"item": item, "inner": inner}
	e.item.visible = true
	e.inner.scale = Vector2.ONE
	e.sig = -1
	e.flip = false
	e.force = true
	e.cart = false
	e.recs = []
	e.n = null
	return e

func _free_carrier(id: int) -> void:
	var e: Dictionary = _car[id]
	_car.erase(id)
	e.item.visible = false
	e.a = null
	e.n = null
	_pool_car.append(e)
