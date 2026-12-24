extends Node2D
## Breaking feels real (DESIGN row "Breaking feels real", lane breakfx). VIEW ONLY: reads the sim, never writes
## it; the sim's result stays instant. Cosmetic randomness comes from this node's own RNG, never the sim's.
##
## - While something is worked (hero hand-gathering, a colonist's gather/harvest, a mine cycle) the object is
##   lifted out of game/object_layer.gd and drawn here: break stages from the sim's work progress (axe notch on
##   a tree, cracks on a boulder or a bare rock tile), a shake / rustle on each hit (the chop and attack anims
##   loop every 0.6 s, impact at 0.3 s), wood chips + leaves, stone chips, leaves + berries, stalk bits, ore chips.
## - When the tile changes: trees topple AWAY from whoever chopped them, bounce, raise dust and a leaf burst,
##   leave the stump (the static layer) and turn into a log pile that is taken; boulders and rock split into
##   chunks that scatter and settle; bushes burst berries and leaves; crops get their stalks cut.
## - Buildings that vanish (deconstructed, burned down, cancelled sites) shed pieces, then sink into a dust
##   cloud and leave rubble; creatures and colonists that die fall over, then fade.
## Falling trees are cosmetic and hurt nobody (DESIGN default).
##
## Perf: particles live in fixed packed arrays (PART_CAP) drawn by this node in one batched pass; big sprites
## are pooled y-sorted Piece nodes (PIECE_CAP); nothing allocates per frame; nothing updates when nothing is
## live (the sim is only polled when its tick advances); off-screen particles are not drawn and off-screen
## pieces are hidden. Over the caps new FX are dropped (counted in `dropped`), never grown.
##
## Hauling-lane API (DESIGN "Hauling (real carrying)": a felled trunk lies on the ground until cut and carried):
##   fell(tile, dir) -> handle      start a fall at a tile (dir = the way it falls); returns 0 if no room
##   keep(handle)                   the trunk stays lying (no auto log pile, no fade) until to_logs / release
##   to_logs(handle)                trunk -> log pile now (stays while kept)
##   release(handle)                fade out and free
##   handle_at(tile) -> handle      the live fall on a tile (0 = none); is_live(handle)
##   keep_felled = true             keep every felled trunk automatically
##   signal felled(tile, handle)    a tree just hit the ground
## Hook (game/main.gd): `break_fx = BreakFX.new(); world_root.add_child(break_fx); break_fx.setup(colony_view,
## objects, ysort)`; it reads colony_view.sim / origin / cam_ux each frame (main sets them).

signal felled(tile: Vector2i, handle: int)
## lane sfx: a sound moment (game/audio/sfx_events.gd plays it). id = a game/audio/sfx.gd id; wx/wy world px near
## the camera (x unwrapped like the FX); hero = the hero did it (else a colonist / the world). View-only.
signal sound(id: String, wx: float, wy: float, hero: bool)

const Defs = preload("res://sim/defs.gd")
const Art = preload("res://game/art/art.gd")
const Industry = preload("res://game/art/recipes/industry.gd")
const ObjectLayer = preload("res://game/object_layer.gd")
const MeView = preload("res://game/me_view.gd")
const Hauling = preload("res://sim/hauling.gd")
const Hazards = preload("res://sim/hazards.gd")
const TBA = preload("res://game/art/transport_building_art.gd")   # v0.2.3 transport: port art per water side
const T = Defs.Terrain
const TPX := Defs.TILE_PX
const SUB_PER_PX := Defs.SUB / Defs.TILE_PX
const WPX := float(Defs.WORLD_W * Defs.TILE_PX)

const PART_CAP := 768          # particles (chips, leaves, berries, dust puffs)
const PIECE_CAP := 112         # y-sorted sprites (lifted objects, trunks, chunks, slices, bodies, piles)
const WORK_CAP := 64           # objects being worked at once
const HIT_EVERY := 0.6         # s: chop / attack anim loop (6 frames at 10 fps)
const HIT_AT := 0.3            # s into the loop: the impact frame
const GRACE := 0.45            # s a worked object stays lifted after its worker stops
const STALE_TICKS := 90        # a break first seen this late (map open) skips its animation
const GRAV := 340.0            # px/s^2 for chips and chunks (z axis)

enum { W_TREE, W_BOULDER, W_ROCK, W_BUSH, W_CROP, W_MINE }
enum { P_CHIP, P_LEAF, P_DUST, P_BIT }
enum { FX_FALL, FX_SHATTER, FX_COLLAPSE, FX_DOWN, FX_CUT }

## One pooled sprite in the shared y-sort. Sorts by `position`; `off`/`rot`/`scl` move the drawing without
## moving the sort point (building slices); node rotation / scale / skew pivot on the foot (trees, bodies).
class Piece extends Node2D:
	var tex: Texture2D
	var src := Rect2()
	var dst := Rect2()
	var src2 := Rect2()
	var dst2 := Rect2()
	var two := false
	var a2 := 1.0              # the overlay's alpha (a felled tree's notch fades while it falls)
	var off := Vector2.ZERO
	var rot := 0.0
	var crop := 0.0            # rows cut off the bottom (sinking into the ground)
	var used := false
	# motion state for chunks / slices: world foot (x wrapped), height, velocity, settle time
	var wx := 0.0
	var wy := 0.0
	var z := 0.0
	var vx := 0.0
	var vy := 0.0
	var vz := 0.0
	var spin := 0.0
	var t0 := 0.0
	func _draw() -> void:
		var moved := off != Vector2.ZERO or rot != 0.0
		# pivot = the drawn rect's centre (a flipped dst has a negative width but draws over [x, x + |w|])
		var c := dst.position + dst.size.abs() * 0.5
		if moved:
			draw_set_transform(off + c, rot, Vector2.ONE)
		if crop > 0.0:
			var keep := maxf(0.0, dst.size.y - crop)
			if keep >= 1.0:
				var d := Rect2(dst.position, Vector2(dst.size.x, keep))
				var s := Rect2(src.position, Vector2(src.size.x, keep))
				if moved:
					d.position -= c
				draw_texture_rect_region(tex, d, s)
		else:
			var d2 := Rect2(dst.position - c, dst.size) if moved else dst
			draw_texture_rect_region(tex, d2, src)
			if two and a2 > 0.0:
				draw_texture_rect_region(tex, Rect2(dst2.position - c, dst2.size) if moved else dst2, src2, Color(1.0, 1.0, 1.0, a2))

## A falling tree's ground shadow, drawn under the y-sort like object_layer's and ground_items' shadows (break_fx
## itself draws over everything: particles). See _draw_shade.
class Shade extends Node2D:
	var fx
	func _draw() -> void:
		fx._draw_shade(self)

class Work:
	var key := 0
	var tile := Vector2i.ZERO
	var terrain := 0
	var kind := 0
	var total := 1.0
	var progress := 0.0
	var seen := 0
	var idle := 0.0
	var since := 0.0
	var hits := 0
	var who := Vector2.ZERO      # worker, world px (x wrapped)
	var wx := 0.0                # foot, world px (x wrapped)
	var wy := 0.0
	var piece: Piece
	var name := ""
	var variant := 0
	var flip := false
	var w := 0.0
	var h := 0.0
	var kick := 0.0
	var stage := 0
	var side := 1.0              # +1 = worker on the right
	var ore := -1
	var bid := 0

class Fx:
	var kind := 0
	var t := 0.0
	var handle := 0
	var kept := false
	var logs := false
	var gone := false            # released: fading out
	var gone_t := 0.0
	var tile := Vector2i.ZERO
	var wx := 0.0
	var wy := 0.0
	var mode := 0                # fall: 0 sideways, 1 north (away from the viewer), 2 south
	var sgn := 1.0
	var dir := 0                 # fall: the Hauling dir it lies toward (the sim's trunk DIR when there is one)
	var shadow := ""             # fall: the standing tree's ground shadow (fades out as the lying one fades in)
	var length := 0.0
	var stage := 0
	var leafset := 0
	var hid := false             # fell() hid a standing static tree: show it again at the end
	var still := Vector2.INF     # origin when it last settled: a lying trunk skips all work until it moves
	var main: Piece
	var aux: Piece
	var parts: Array[Piece] = []

var colony_view
var objects
var ysort: Node2D
var art
var atlas: Texture2D
var sim
var me := 0                     # MP-VIEW: my pid (main._push_me); "the hero" for sounds / knock-downs = mine
var keep_felled := false
var dropped := 0               # FX refused at a cap (particles + pieces)
var peak_particles := 0
var peak_pieces := 0
var process_usec := 0          # last frame's CPU time in this node (bench)

var _rng := RandomNumberGenerator.new()
var _shade: Shade
var _shaded := false           # the shade drew something last frame
var _origin := Vector2.ZERO
var _cam_ux := 0.0
var _view := Rect2()           # visible canvas rect (local), grown
var _last_tick := -1
var _drawn := false
var _since_tick := 0.0          # s since the sim tick last advanced (paused = no hits)

# particles (struct of arrays, fixed size)
var _n := 0
var _p := PackedVector3Array()   # x (unwrapped near the camera), y (ground line), z (height)
var _v := PackedVector3Array()
var _age := PackedFloat32Array()
var _life := PackedFloat32Array()
var _ph := PackedFloat32Array()
var _sp := PackedInt32Array()
var _nf := PackedInt32Array()
var _ty := PackedInt32Array()
var _psrc: Array[Rect2] = []
var _poff := PackedVector2Array()
var S_CHIP_WOOD := 0
var S_CHIP_STONE := 0
var S_CHIP_COAL := 0
var S_CHIP_IRON := 0
var S_LEAF := 0
var S_NEEDLE := 0
var S_BERRY := 0
var S_STALK := 0
var S_SPLINTER := 0
var S_STRAW := 0
var S_DUST := 0

var _pieces: Array[Piece] = []
var _free: Array[Piece] = []
var _works := {}               # key -> Work (tile key; mines use -1 - building id)
var _fx: Array[Fx] = []
var _handles := {}             # handle -> Fx
var _next_handle := 1
var _drop: Array = []          # reused scratch list
var _btrack := {}              # building id -> dict (last seen)
var _bsum := -1
var _ctrack := {}              # creature id -> dict
var _csum := -1
var _cleft := {}               # creature id -> faces left
var _atrack := {}              # colonist id -> dict
var _asum := -1
var _mine_left := {}           # mine id -> deposit units left last poll
# PvP fog (MP): a rival's building FX only on tiles I explored; a rival's colonist / hero FX only in my live vision.
var _rival := {}               # tracked building / colonist id -> true: it belongs to a colony other than mine
var _fog_ex = null             # my explore this poll (MP only)
var _rival_me := 0             # _my_pid() _rival was flagged for (re-flagged if main pushes another me)

func setup(p_colony_view, p_objects, p_ysort: Node2D) -> void:
	colony_view = p_colony_view
	objects = p_objects
	ysort = p_ysort
	art = Art.get_set()
	atlas = art.atlas
	_rng.seed = 0x6b726561     # fixed: cosmetic only, never the sim's RNG
	# (packed arrays are values: resize each one itself, not through a loop variable)
	_p.resize(PART_CAP); _v.resize(PART_CAP)
	_age.resize(PART_CAP); _life.resize(PART_CAP); _ph.resize(PART_CAP)
	_sp.resize(PART_CAP); _nf.resize(PART_CAP); _ty.resize(PART_CAP)
	S_CHIP_WOOD = _sprite_set("break/chip_wood/", 3)
	S_CHIP_STONE = _sprite_set("break/chip_stone/", 3)
	S_CHIP_COAL = _sprite_set("break/chip_coal/", 2)
	S_CHIP_IRON = _sprite_set("break/chip_iron/", 2)
	S_LEAF = _sprite_set("break/leaf/", 4)
	S_NEEDLE = _sprite_set("break/needle/", 4)
	S_BERRY = _sprite_set("break/berry/", 2)
	S_STALK = _sprite_set("break/stalk/", 2)
	S_SPLINTER = _sprite_set("break/splinter/", 2)
	S_STRAW = _sprite_set("break/straw/", 1)
	S_DUST = _sprite_set("break/dust/", 6)
	for i in PIECE_CAP:
		var p := Piece.new()
		p.tex = atlas
		p.visible = false
		ysort.add_child(p)
		_pieces.append(p)
		_free.append(p)
	_shade = Shade.new()
	_shade.fx = self
	var host := ysort.get_parent()
	if host != null:
		host.add_child(_shade)
		host.move_child(_shade, ysort.get_index())     # just under the y-sort, over the ground
	else:
		add_child(_shade)

func _sprite_set(prefix: String, n: int) -> int:
	var first := _psrc.size()
	for i in n:
		var nm := prefix + str(i)
		var r := Rect2(art.regions.get(nm, Rect2i()))
		_psrc.append(r)
		_poff.append(Vector2(art.origins.get(nm, Vector2i.ZERO)))
	return first

# --- Frame ---------------------------------------------------------------------------------------

func _process(dt: float) -> void:
	if colony_view == null or not is_visible_in_tree():
		return
	var s = colony_view.sim
	if s == null:
		return
	_origin = colony_view.origin
	_cam_ux = colony_view.cam_ux
	var vp := get_viewport()
	var ct := vp.get_canvas_transform()
	_view = (ct.affine_inverse() * Rect2(Vector2.ZERO, vp.get_visible_rect().size)).grow(48.0)
	advance(s, dt)

## One frame of FX against sim `s` (tests and scripts call it directly).
func advance(s, dt: float) -> void:
	var t0 := Time.get_ticks_usec()
	if s != sim or int(s.tick) < _last_tick or int(s.tick) - _last_tick > 120:
		reset(s)      # new game, load, or a jump: start clean, no FX for what changed meanwhile
	_since_tick += dt
	if int(s.tick) != _last_tick:
		_last_tick = int(s.tick)
		_since_tick = 0.0
		_poll()
	if _works.is_empty() and _fx.is_empty() and _n == 0:
		if _drawn:
			_drawn = false
			queue_redraw()
		if _shaded:
			_shaded = false
			_shade.queue_redraw()
		process_usec = 0
		return
	_update_works(dt)
	_update_fx(dt)
	_update_particles(dt)
	position = -_origin
	_drawn = true
	queue_redraw()
	if _shade != null:
		var sh := false
		for f in _fx:
			if _shades(f):
				sh = true
				break
		if sh or _shaded:
			_shaded = sh
			_shade.position = Vector2.ZERO if _shade.get_parent() == self else -_origin
			_shade.queue_redraw()
	process_usec = Time.get_ticks_usec() - t0

## Forget everything (new game, load): lifted objects go back, pieces and particles are freed.
func reset(s) -> void:
	var trees: Array[Vector2i] = []
	for key in _works:
		var w: Work = _works[key]
		if w.kind == W_TREE and w.piece != null:
			trees.append(w.tile)       # owns_tree() may have hidden a trunk pile there (felling frame)
		_end_work(w)
	_works.clear()
	for f in _fx:
		_free_fx(f)
	_fx.clear()
	_handles.clear()
	for t in trees:
		felled.emit(t, 0)
	_n = 0
	sim = s
	_last_tick = int(s.tick) if s != null else -1
	_btrack.clear(); _ctrack.clear(); _atrack.clear(); _cleft.clear(); _mine_left.clear(); _rival.clear()
	_bsum = -1; _csum = -1; _asum = -1
	if s != null:
		_track_all()

func _near_x(wx: float) -> float:
	var d := fposmod(wx - fposmod(_cam_ux, WPX) + WPX * 0.5, WPX) - WPX * 0.5
	return _cam_ux + d

func _local(wx: float, wy: float) -> Vector2:
	return Vector2(_near_x(wx) - _origin.x, wy - _origin.y)

static func _wrap_dx(d: float) -> float:
	return fposmod(d + WPX * 0.5, WPX) - WPX * 0.5

func pieces_used() -> int:
	return PIECE_CAP - _free.size()

func particles_live() -> int:
	return _n

func works_live() -> int:
	return _works.size()

func fx_live() -> int:
	return _fx.size()

# --- Polling the sim (only when its tick advances) ----------------------------------------------

func _poll() -> void:
	var c = sim.colony
	var tick: int = sim.tick
	var mp := MeView.is_mp(sim)
	var my := _my_pid()
	_fog_ex = MeView.explore(sim, my) if mp else null
	if my != _rival_me:
		_reflag(my)
	if sim.hero_gather >= 0 and sim.hero_work > 0 and sim.hero_step(Defs.key_tile(int(sim.hero_gather))) == "cut":
		if not mp or my == 0 or MeView.sees_live(_fog_ex, sim.hero_x / Defs.SUB, sim.hero_y / Defs.SUB):   # PvP fog: a rival hero in my vision
			_mark(int(sim.hero_gather), sim.hero_work_frac(), -1.0, sim.hero_x, sim.hero_y, tick)   # hauling: the fell step only (buck / pick up come after)
	if mp:
		# MP-VIEW: every present hero's fell step (pid 0 above reads the compat fields), via the sim's _for queries
		for pid in range(1, sim.players.size()):
			var pl = sim.players[pid]
			if not pl.present:
				continue
			var h = pl.hero
			if int(h.gather) >= 0 and int(h.work) > 0 and sim.hero_step_for(Defs.key_tile(int(h.gather)), pid) == "cut":
				if pid == my or MeView.sees_live(_fog_ex, int(h.x) / Defs.SUB, int(h.y) / Defs.SUB):
					_mark(int(h.gather), sim.hero_work_frac_for(pid), -1.0, int(h.x), int(h.y), tick)
	var asum := _poll_agents(c, tick, mp and my != 0)
	if mp:
		for pid in range(1, sim.players.size()):   # MP-VIEW: every colony's colonists work and fall (ids world-unique)
			asum += _poll_agents(sim.players[pid].colony, tick, pid != my)
	if asum != _asum:
		_diff_agents(c)
		_asum = asum
	var bsum := _poll_buildings(c, mp and my != 0)
	if mp:
		for pid in range(1, sim.players.size()):   # MP-VIEW: every colony's buildings collapse
			bsum += _poll_buildings(sim.players[pid].colony, pid != my)
	if bsum != _bsum:
		_diff_buildings(c)
		_bsum = bsum
	var csum := 0
	for cr in sim.creatures.list:
		csum += int(cr.id) * 7 + 1
		var dx := Defs.wrap_delta_sub(cr.x, cr.px)
		if dx != 0:
			_cleft[cr.id] = dx < 0
	if csum != _csum:
		_diff_creatures()
		_csum = csum
	# works no longer marked this tick: broken (tile changed) or abandoned (grace, then dropped)
	for key in _works:
		var w: Work = _works[key]
		if w.kind == W_MINE:
			continue
		var now: int = sim.world.tile(w.tile.x, w.tile.y)
		if now != w.terrain:
			_drop.append(key)
	for key in _drop:
		var w: Work = _works[key]
		_works.erase(key)
		_break(w, tick - w.seen > STALE_TICKS)
	_drop.clear()

## Colony `c`'s colonists at work this tick: marks their works; returns the agent id checksum.
## `fog` (MP, a rival colony): only colonists in my live vision mark works.
func _poll_agents(c, tick: int, fog := false) -> int:
	if c == null:
		return 0                 # a player with no colony
	var asum := 0
	for a in c.agents:
		asum += int(a.id) * 7 + 1
		var tk = a.task
		if not (tk is Dictionary) or not tk.get("w", false):
			continue
		if fog and not MeView.sees_live(_fog_ex, int(a.x) / Defs.SUB, int(a.y) / Defs.SUB):
			continue
		var k: String = tk.get("k", "")
		if k == "gather":
			_mark(int(tk.get("t", -1)), -1.0, float(a.work), a.x, a.y, tick)
		elif k == "farm" and tk.get("op", "") == "harvest":
			_mark(int(tk.get("t", -1)), 1.0 - float(a.work) / (Defs.FARM_HARVEST_TICKS * 100), -1.0, a.x, a.y, tick)
		elif k == "craft":
			var b = c.building(int(tk.get("b", 0)))
			if b != null and b.kind == "mine":
				_mark_mine(b, a, tick)
	return asum

## Colony `c`'s buildings this tick: mines that ran dry crumble; returns the building id checksum.
## `fog` (MP, a rival colony): a mine crumbles only on tiles I explored.
func _poll_buildings(c, fog := false) -> int:
	if c == null:
		return 0
	var bsum := 0
	for b in c.buildings:
		bsum += int(b.id) * 7 + 1
		if b.kind == "mine" and b.done:
			var left: int = c.deposit_left(int(b.get("dep", -1)))
			var was: int = _mine_left.get(b.id, left)
			_mine_left[b.id] = left
			if left == 0 and was > 0 and not (fog and not _sees_b(b)):
				_crumble_pile(b)
	return bsum

## A worker is on tile `key`: progress 0..1 (or from `left` work units when progress < 0).
func _mark(key: int, progress: float, left: float, sx: int, sy: int, tick: int) -> void:
	if key < 0:
		return
	var w: Work = _works.get(key)
	if w == null:
		w = _start_work(key)
		if w == null:
			return
	if progress < 0.0:
		progress = 1.0 - left / w.total
	w.progress = clampf(progress, 0.0, 1.0)
	w.seen = tick
	w.idle = 0.0
	w.who = Vector2(float(sx) / SUB_PER_PX, float(sy) / SUB_PER_PX)

func _start_work(key: int) -> Work:
	if _works.size() >= WORK_CAP:
		dropped += 1
		return null
	var p := Defs.key_tile(key)
	var t: int = sim.world.tile(p.x, p.y)
	var kind := -1
	match t:
		T.FOREST: kind = W_TREE
		T.BOULDER: kind = W_BOULDER
		T.ROCK: kind = W_ROCK
		T.BUSH: kind = W_BUSH
		T.RIPE: kind = W_CROP
	if kind < 0:
		return null
	var w := Work.new()
	w.key = key
	w.tile = p
	w.terrain = t
	w.kind = kind
	w.total = float(Defs.GATHER[t][3] * 100) if Defs.GATHER.has(t) else float(Defs.FARM_HARVEST_TICKS * 100)
	var sp: Array = objects.object_sprite(p.x, p.y, t) if objects != null else []
	if sp.is_empty():
		w.wx = p.x * TPX + 16.0
		w.wy = p.y * TPX + 16.0
		if kind == W_ROCK:
			w.piece = _take()
			if w.piece != null:
				w.piece.visible = false
		_works[key] = w
		return w
	w.name = sp[0]
	w.flip = sp[2]
	# notch / crack stages exist only for today's tree/<n> and boulder/<n>: a biome sprite (bio/<key>/...) keeps its
	# own look (variant -1) instead of turning into the default sprite's stage art
	w.variant = w.name.get_slice("/", 1).to_int() if w.name.begins_with("tree/") or w.name.begins_with("boulder/") else -1
	var foot: Vector2 = sp[1]
	w.wx = p.x * TPX + foot.x
	w.wy = p.y * TPX + foot.y
	var r: Rect2i = art.regions.get(w.name, Rect2i())
	w.w = r.size.x
	w.h = r.size.y
	w.piece = _take()
	if w.piece != null:
		_sprite(w.piece, w.name, w.flip)
		objects.set_hidden(p.x, p.y, true)
	_works[key] = w
	return w

func _mark_mine(b: Dictionary, a: Dictionary, tick: int) -> void:
	var key := -1 - int(b.id)
	var w: Work = _works.get(key)
	if w == null:
		if _works.size() >= WORK_CAP:
			return
		w = Work.new()
		w.key = key
		w.kind = W_MINE
		w.bid = int(b.id)
		var foot := Vector2(b.x * TPX + b.w * TPX * 0.5, b.y * TPX + b.h * TPX - 1)
		w.wx = foot.x + Industry.MINE_PILE.x
		w.wy = foot.y + Industry.MINE_PILE.y
		w.total = float(int(Defs.bdef("mine").craft.ticks) * 100)
		_works[key] = w
	w.ore = int(b.get("ore", -1))
	w.progress = clampf(1.0 - float(a.work) / w.total, 0.0, 1.0)
	w.seen = tick
	w.idle = 0.0
	w.who = Vector2(float(a.x) / SUB_PER_PX, float(a.y) / SUB_PER_PX)

## Hand a worked object back to the static layer (worker left, or reset).
func _end_work(w: Work) -> void:
	if w.piece != null:
		_give(w.piece)
		w.piece = null
	if w.kind != W_MINE and w.kind != W_ROCK and objects != null:
		objects.set_hidden(w.tile.x, w.tile.y, false)

func _update_works(dt: float) -> void:
	for key in _works:
		var w: Work = _works[key]
		if w.seen != _last_tick:
			w.idle += dt
			if w.idle >= GRACE:
				_drop.append(key)
				continue
		elif _since_tick < 0.25:
			w.since += dt
			var ph := w.since - HIT_AT
			if ph >= 0.0 and int(ph / HIT_EVERY) >= w.hits:
				w.hits += 1
				_hit(w)
		w.kick = maxf(0.0, w.kick - dt * 3.4)
		var st := clampi(int(w.progress * 4.0), 0, 3)
		if w.hits > 0:
			st = maxi(st, 1)
		if st != w.stage:
			w.stage = st
			_show_stage(w)
		var p := w.piece
		if p == null:
			continue
		var osc := sin(w.since * 44.0) * w.kick
		var pos := _local(w.wx, w.wy)
		match w.kind:
			W_TREE:
				var sk := 0.05 * osc
				if p.skew != sk:
					p.skew = sk
			W_BOULDER:
				pos.x += roundf(osc)
			W_BUSH, W_CROP:
				pos.x += roundf(osc * 1.6)
			W_ROCK:
				pos.y -= 15.0          # sort at the tile's top edge: anyone on the tile draws over the cracks
		if p.position != pos:
			p.position = pos
		var vis := _view.grow(maxf(w.h, 32.0)).has_point(pos) and (w.kind != W_ROCK or w.stage > 0)
		if p.visible != vis:
			p.visible = vis
	for key in _drop:
		var w: Work = _works[key]
		_works.erase(key)
		_end_work(w)
	_drop.clear()

func _show_stage(w: Work) -> void:
	var p := w.piece
	match w.kind:
		W_TREE:
			if p != null and w.stage > 0 and w.variant >= 0:
				var nm := "break/notch/%d/%d" % [w.variant, w.stage]
				if art.regions.has(nm):
					# the notch faces the chopper
					_overlay(p, nm, w.side < 0.0)
		W_BOULDER:
			if p != null:
				var nm2 := "break/boulder/%d/%d" % [w.variant, w.stage] if w.stage > 0 and w.variant >= 0 else w.name
				if art.regions.has(nm2):
					_sprite(p, nm2, w.flip)
		W_ROCK:
			if p != null:
				if w.stage > 0:
					_sprite(p, "break/crack/%d" % w.stage, false, 15.0)
					p.visible = true
				else:
					p.visible = false

## One impact: shake / rustle + bits flying from the side the worker hits.
func _hit(w: Work) -> void:
	var dxw := _wrap_dx(w.who.x - w.wx)
	w.side = 1.0 if dxw >= 0.0 else -1.0
	if w.kind == W_TREE and w.stage > 0:
		_show_stage(w)
	w.kick = 1.0
	var x := _near_x(w.wx)
	var y := w.wy
	var sd := w.side
	_sound(HIT_SOUND[w.kind] if w.kind < HIT_SOUND.size() else "", x, y, w)
	match w.kind:
		W_TREE:
			_burst(P_CHIP, S_CHIP_WOOD, 3, x + sd * 3.0, y + 1.0, 4.0, 2 + _rng.randi() % 2, 26.0, 70.0, sd * 22.0, 0.9)
			var ls := _leaves(w.name)
			for k in (2 + _rng.randi() % 3) if ls >= 0 else 0:
				_emit(P_LEAF, ls, 4, x + _rng.randf_range(-0.32, 0.32) * w.w, y + _rng.randf_range(-3.0, 5.0),
					w.h * _rng.randf_range(0.45, 0.85), _rng.randf_range(-8.0, 8.0), _rng.randf_range(0.0, 5.0), 0.0,
					_rng.randf_range(2.0, 2.8))
		W_BOULDER, W_ROCK:
			var zc := 6.0 if w.kind == W_BOULDER else 1.0
			_burst(P_CHIP, S_CHIP_STONE, 3, x + sd * 5.0, y - 2.0, zc, 2 + _rng.randi() % 2, 30.0, 80.0, sd * 25.0, 0.8)
			if _rng.randf() < 0.5:
				_emit(P_DUST, S_DUST, 6, x + sd * 4.0, y, 0.0, sd * 6.0, 0.0, 6.0, 0.5)
		W_BUSH:
			for k in 1 + _rng.randi() % 2:
				_emit(P_LEAF, S_LEAF, 4, x + _rng.randf_range(-8.0, 8.0), y + 1.0, _rng.randf_range(8.0, 16.0),
					_rng.randf_range(-10.0, 10.0), _rng.randf_range(0.0, 4.0), 10.0, _rng.randf_range(1.0, 1.5))
			if _rng.randf() < 0.6:
				_burst(P_BIT, S_BERRY, 2, x, y, 10.0, 1, 24.0, 60.0, -sd * 18.0, 0.9)
		W_CROP:
			_burst(P_BIT, S_STALK, 2, x, y, 8.0, 1, 18.0, 50.0, -sd * 14.0, 0.8)
		W_MINE:
			var ore_set := S_CHIP_COAL if w.ore == Defs.Res.COAL else (S_CHIP_IRON if w.ore == Defs.Res.IRON_ORE else S_CHIP_STONE)
			_burst(P_CHIP, ore_set, 2, x, y - 3.0, 4.0, 2 + _rng.randi() % 2, 26.0, 75.0, 0.0, 0.8)
			if _rng.randf() < 0.4:
				_emit(P_DUST, S_DUST, 6, x, y, 0.0, 0.0, 0.0, 6.0, 0.5)

## The worked tile changed: play its break (or, if seen too late, just hand it back).
func _break(w: Work, late: bool) -> void:
	if late or (w.piece == null and w.kind != W_ROCK):
		_end_work(w)
		return
	var x := _near_x(w.wx)
	var y := w.wy
	if w.kind == W_TREE:
		_sound("tree_fall", x, y, w)
	elif w.kind == W_BOULDER or w.kind == W_ROCK:
		_sound("rock_break", x, y, w)
	match w.kind:
		W_TREE:
			var away := Vector2(_wrap_dx(w.wx - w.who.x), w.wy - w.who.y)
			var p := w.piece
			w.piece = null
			p.skew = 0.0
			objects.set_hidden(w.tile.x, w.tile.y, false)
			# fall the way the sim's trunk lies (its DIR, from the chopper's TILE) so the landing pose IS the pile's
			# pose (ground_items._pose); the worker's px offset only decides when there is no trunk to match
			var f: Fx = _handles.get(_start_fall(p, w.tile, w.wx, w.wy, away, _leaves(w.name), false, _trunk_dir(w.tile)))
			if f != null:
				f.shadow = _shadow_name(w.name)
		W_BOULDER, W_ROCK:
			_end_work(w)
			_shatter(w.wx, w.wy, w.kind == W_BOULDER)
		W_BUSH:
			_end_work(w)
			for k in 4 + _rng.randi() % 3:
				_burst(P_BIT, S_BERRY, 2, x + _rng.randf_range(-5.0, 5.0), y, 9.0, 1, 34.0, 80.0, 0.0, 1.0)
			for k in 4:
				_emit(P_LEAF, S_LEAF, 4, x + _rng.randf_range(-9.0, 9.0), y + 1.0, _rng.randf_range(8.0, 18.0),
					_rng.randf_range(-14.0, 14.0), _rng.randf_range(0.0, 5.0), 18.0, _rng.randf_range(1.2, 1.8))
		W_CROP:
			_cut_crop(w)

## lane sfx: hit sound per work kind (index = W_*); "" = none.
const HIT_SOUND := ["chop", "mine_rock", "mine_rock", "pick_bush", "harvest_crop", "mine_rock"]

## MP-VIEW: my pid in a shared world, else 0 (a stray `me` at N=1 never indexes past players[0]).
func _my_pid() -> int:
	return me if MeView.is_mp(sim) and me >= 0 and me < sim.players.size() else 0

func _sound(id: String, x: float, y: float, w: Work) -> void:
	if id == "" or not has_connections("sound"):
		return
	var hero := false
	if sim != null and w != null:
		var pid := _my_pid()   # MP-VIEW: "the hero" = MY hero (0 at N=1: the compat fields, as before)
		hero = absf(_wrap_dx(w.who.x - float(MeView.hero_x(sim, pid)) / SUB_PER_PX)) < 3.0 and absf(w.who.y - float(MeView.hero_y(sim, pid)) / SUB_PER_PX) < 3.0
	sound.emit(id, x, y, hero)

# --- Trees ----------------------------------------------------------------------------------------

## `dir` >= 0: the Hauling dir the sim's trunk lies toward (0 E .. 7 NE): the fall takes the pose
## ground_items._pose draws that trunk in (S, N, W for SW / W / NW, else E), so the landing hands over without a pop.
## Else `away` (worker -> tree, px) picks the side.
func _start_fall(p: Piece, tile: Vector2i, wx: float, wy: float, away: Vector2, leaves: int, hid: bool, dir := -1) -> int:
	var f := Fx.new()
	f.kind = FX_FALL
	f.tile = tile
	f.wx = wx
	f.wy = wy
	f.main = p
	f.hid = hid
	f.length = p.src.size.y
	f.leafset = leaves
	f.kept = keep_felled
	if dir >= 0:
		f.dir = dir
		match dir:
			2: f.mode = 2
			6: f.mode = 1
			3, 4, 5:
				f.mode = 0
				f.sgn = -1.0
			_:
				f.mode = 0
				f.sgn = 1.0
	else:
		if absf(away.x) >= absf(away.y) * 0.6 or away.length() < 1.0:
			f.mode = 0
			f.sgn = 1.0 if away.x >= 0.0 else -1.0
		else:
			f.mode = 1 if away.y < 0.0 else 2
		f.dir = (0 if f.sgn > 0.0 else 4) if f.mode == 0 else (6 if f.mode == 1 else 2)
	f.handle = _next_handle
	_next_handle += 1
	_handles[f.handle] = f
	_fx.append(f)
	return f.handle

## The Hauling dir of the felled trunk lying on `tile` (any colony's ground: MP falls show on every peer), or -1.
## STUMP is a DIG tile, so the sim drops the trunk on the tree's own tile (sim/colony.gd _harvest_tile).
func _trunk_dir(tile: Vector2i) -> int:
	if sim == null:
		return -1
	var d := _trunk_dir_in(sim.colony, tile)
	if d < 0 and MeView.is_mp(sim):
		for pid in range(1, sim.players.size()):
			d = _trunk_dir_in(sim.players[pid].colony, tile)
			if d >= 0:
				break
	return d

static func _trunk_dir_in(c, tile: Vector2i) -> int:
	var g = c.get("ground") if c != null else null
	if g == null:
		return -1
	var p = g.pile_at(tile.x, tile.y)
	if p == null or int(p[Hauling.K]) != Hauling.TRUNK:
		return -1
	return clampi(int(p[Hauling.DIR]), 0, 7)

## The ground shadow object_layer draws under a standing tree sprite (its _fill_row FOREST branch).
func _shadow_name(name: String) -> String:
	var sh := name + ".shadow"
	return sh if art.regions.has(sh) else "shadow/xl"

## ground_items' hand-over test (main.gd): true while a falling tree still owns `tile`, so the trunk pile the sim
## dropped there (and the logs it may turn into mid-fall at high speed) waits for the landing. Also true in the
## felling frame itself: ground_items rebuilds before this node polls, so a chopped tree whose tile just changed
## counts before its fall has started (the same test _poll / _break use: a W_TREE work with a piece, not stale).
func owns_tree(tile: Vector2i) -> bool:
	if handle_at(tile) != 0:
		return true
	if sim == null:
		return false
	var w: Work = _works.get(Defs.tkey(posmod(tile.x, Defs.WORLD_W), tile.y))
	return w != null and w.kind == W_TREE and w.piece != null and int(sim.world.tile(w.tile.x, w.tile.y)) != w.terrain \
			and int(sim.tick) - w.seen <= STALE_TICKS

## What a tree sheds (chop hits, landing): S_NEEDLE / S_LEAF, or -1 = nothing (cactus, charred). tree/<n>: n % 3 == 1
## is the pine; a biome tree (bio/<key>/<species><n>...) by its species word. Cached per sprite name.
const NEEDLE_WORDS := ["pine", "spruce", "fir", "larch", "juniper", "cypress"]
const BARE_WORDS := ["cactus", "charred"]
## Biomes whose trees are mushrooms, crystals, iron, salt, bone, coral, sinter or stone: nothing green falls off them.
const BARE_BIOMES := ["fungal", "crystal", "rust", "salt", "barren", "bone", "coral", "geyser"]
var _leaf_of := {}
func _leaves(name: String) -> int:
	var v = _leaf_of.get(name)
	if v != null:
		return v
	var ls := S_LEAF
	if name.begins_with("tree/"):
		ls = S_NEEDLE if name.get_slice("/", 1).to_int() % 3 == 1 else S_LEAF
	elif name.begins_with("bio/"):
		var seg := name.get_slice("/", 2)
		while seg.length() > 0 and seg.unicode_at(seg.length() - 1) >= 48 and seg.unicode_at(seg.length() - 1) <= 57:
			seg = seg.left(seg.length() - 1)
		seg = seg.get_slice("_", 0)
		ls = S_NEEDLE if seg in NEEDLE_WORDS else (-1 if seg in BARE_WORDS or name.get_slice("/", 1) in BARE_BIOMES else S_LEAF)
	_leaf_of[name] = ls
	return ls

## 0 = standing, 1 = flat on the ground: creak, accelerate, hit, one bounce, settle.
static func fall_curve(t: float) -> float:
	if t < 0.28:
		return 0.05 * t / 0.28
	if t < 0.9:
		var v := (t - 0.28) / 0.62
		return 0.05 + 0.95 * pow(v, 2.2)
	if t < 1.3:
		var v2 := (t - 0.9) / 0.4
		return 1.0 - 0.1 * absf(sin(PI * 1.5 * v2)) * (1.0 - v2)
	return 1.0

const LIE_UNTIL := 2.7         # s: the trunk lies this long, then turns into logs
const LOGS_UNTIL := 4.0        # s: the log pile is taken (fades) here
const END_AT := 4.35

func _update_fall(f: Fx, dt: float) -> bool:
	var p := f.main
	if f.gone:
		# released: whatever is left (trunk or pile) fades out in 3 steps
		f.gone_t += dt
		var ag := 1.0 - f.gone_t / 0.3
		var step := 0.0 if ag <= 0.0 else (0.34 if ag < 0.34 else (0.67 if ag < 0.67 else 1.0))
		if p != null:
			p.modulate.a = minf(p.modulate.a, step)
		if f.aux != null:
			f.aux.modulate.a = minf(f.aux.modulate.a, step)
		return f.gone_t < 0.32
	if f.logs:
		f.t = maxf(f.t, LIE_UNTIL)
	if f.kept:
		f.t = minf(f.t, LIE_UNTIL + 0.45 if f.logs else 1.35)    # hold lying (or as a pile) until released
	var resting := f.stage == 1 and f.t > 1.31 and f.t < LIE_UNTIL
	if resting and f.still == _origin:
		return true                                  # lying still, nothing moved: costs one compare
	f.still = _origin if resting else Vector2.INF
	# the landing frame lies exactly flat (fall_curve is just under 1 there): it is the pose the pile takes over in
	var lands := f.stage == 0 and f.t >= 0.9
	var u := 1.0 if lands else fall_curve(f.t)
	var pos := _local(f.wx, f.wy)
	if p != null:
		# node writes reach the renderer: only when something changed (a lying trunk costs ~nothing)
		if p.position != pos:
			p.position = pos
		if f.stage == 0 and p.two:
			# the chop notch fades out while the tree goes over (in 3 steps); the lying trunk has none
			var na := 0.0 if lands else 1.0 - f.t / 0.6
			na = 0.0 if na <= 0.0 else (0.34 if na < 0.34 else (0.67 if na < 0.67 else 1.0))
			if p.a2 != na:
				p.a2 = na
				p.queue_redraw()
			if na <= 0.0:
				p.two = false
		match f.mode:
			0:
				if lands:
					# exact axes (no cos(PI / 2) fuzz), as ground_items._pose: pixel art stays crisp
					p.transform = Transform2D(Vector2(0.0, f.sgn), Vector2(-f.sgn, 0.0), pos)
				else:
					var ro := f.sgn * u * PI * 0.5
					if p.rotation != ro:
						p.rotation = ro
			1:
				var sc := Vector2(1.0, 1.0 - u * 0.5)
				if p.scale != sc:
					p.scale = sc
			2:
				var sc2 := Vector2(1.0, 1.0 - u * 1.5)
				if p.scale != sc2:
					p.scale = sc2
		var vis := _view.grow(f.length).has_point(pos)
		if p.visible != vis:
			p.visible = vis
	if f.stage == 0 and f.t >= 0.9:
		f.stage = 1
		_impact(f)
	if f.stage == 1 and f.t >= LIE_UNTIL and (not f.kept or f.logs):
		f.stage = 2
		_to_pile(f)
	if f.stage >= 2 and p != null:
		var a := 1.0 - (f.t - LIE_UNTIL) / 0.3
		_fade(p, a)
		if a <= 0.0:
			_give(p)
			f.main = null
	if f.aux != null:
		f.aux.position = _local(f.aux.wx, f.aux.wy)
		var a2 := (f.t - LIE_UNTIL) / 0.2
		if not f.kept:
			a2 = minf(a2, (END_AT - f.t) / 0.3)
		_fade(f.aux, a2)
		f.aux.visible = _view.grow(32.0).has_point(f.aux.position)
	return f.t < END_AT or f.kept

## The trunk lands: dust along it, a leaf burst from the canopy, chips off the stump.
func _impact(f: Fx) -> void:
	var x := _near_x(f.wx)
	var y := f.wy
	var d := Vector2(f.sgn, 0.0) if f.mode == 0 else (Vector2(0.0, -0.5) if f.mode == 1 else Vector2(0.0, 0.5))
	for k in 5:
		var q := 0.22 + 0.19 * k
		var at := Vector2(x, y) + d * f.length * q
		_emit(P_DUST, S_DUST, 6, at.x + _rng.randf_range(-2.0, 2.0), at.y + _rng.randf_range(1.0, 4.0), 0.0,
			d.x * 10.0 + _rng.randf_range(-6.0, 6.0), _rng.randf_range(-2.0, 3.0), _rng.randf_range(4.0, 9.0),
			_rng.randf_range(0.55, 0.8))
	for k in 12 if f.leafset >= 0 else 0:
		var q2 := _rng.randf_range(0.55, 1.0)
		var at2 := Vector2(x, y) + d * f.length * q2
		_emit(P_LEAF, f.leafset, 4, at2.x + _rng.randf_range(-6.0, 6.0), at2.y + _rng.randf_range(-6.0, 8.0),
			_rng.randf_range(2.0, 12.0), _rng.randf_range(-22.0, 22.0), _rng.randf_range(-6.0, 6.0),
			_rng.randf_range(30.0, 60.0), _rng.randf_range(1.6, 2.4))
	_burst(P_CHIP, S_CHIP_WOOD, 3, x, y, 3.0, 3, 30.0, 60.0, 0.0, 0.9)
	felled.emit(f.tile, f.handle)

## Trunk -> a small log pile at its middle (the logs the gatherer carries off).
func _to_pile(f: Fx) -> void:
	var p := _take()
	if p == null:
		return
	var d := Vector2(f.sgn, 0.0) if f.mode == 0 else (Vector2(0.0, -0.5) if f.mode == 1 else Vector2(0.0, 0.5))
	var at := Vector2(f.wx, f.wy) + d * f.length * 0.45 + Vector2(0.0, 3.0)
	p.wx = fposmod(at.x, WPX)
	p.wy = roundf(at.y)
	p.wx = roundf(p.wx)
	_sprite(p, "break/logs", f.sgn < 0.0)
	p.modulate.a = 0.0
	p.position = _local(p.wx, p.wy)
	p.visible = true
	f.aux = p
	var x := _near_x(p.wx)
	_burst(P_CHIP, S_CHIP_WOOD, 3, x, p.wy, 3.0, 4, 26.0, 55.0, 0.0, 0.8)
	_emit(P_DUST, S_DUST, 6, x, p.wy + 1.0, 0.0, 0.0, 0.0, 6.0, 0.6)

## A falling (or lying, not yet handed over) tree still casts its own shadow: until it lands, or on the landing
## frame itself (released there: ground_items draws the pile's shadow from the next frame on).
static func _shades(f: Fx) -> bool:
	return f.kind == FX_FALL and f.stage < 2 and f.main != null and not (f.gone and f.gone_t > 0.0)

const LIE_SHADOW := [0, 0, 2, 4, 4, 4, 6, 0]   # Hauling dir -> the haul/trunk_shadow the pose lies along (ground_items)

## The standing tree's shadow (object_layer's, kept under it while it was chopped) fades out as it goes over, and
## the lying trunk's (ground_items draws the same one under the pile) fades in, in 3 steps like every fade here.
func _draw_shade(c: CanvasItem) -> void:
	for d in shade_draws():
		c.draw_texture_rect_region(atlas, d[1], d[2], Color(1.0, 1.0, 1.0, d[3]))

## This frame's ground shadows of falling trees: [sprite name, dst Rect2 (world px, x near the camera), src Rect2,
## alpha step] each (the Shade node draws them; tests and tools/qa/treefall_shots.gd read them).
func shade_draws() -> Array:
	var out := []
	for f in _fx:
		if not _shades(f):
			continue
		var u := 1.0 if f.stage > 0 else fall_curve(f.t)
		var foot := Vector2(_near_x(f.wx), f.wy)
		if not _view.grow(f.length).has_point(foot - _origin):
			continue
		if f.shadow != "":
			_shadow_rec(out, f.shadow, foot, 1.0 - u)
		_shadow_rec(out, "haul/trunk_shadow/%d" % LIE_SHADOW[f.dir], foot, u)
	return out

func _shadow_rec(out: Array, name: String, foot: Vector2, a: float) -> void:
	# the nearest third, not the next one up: the lying trunk's shadow is not on the ground from the first frame while
	# the tree still stands upright, and the standing one stays full until the tree has visibly tipped
	var st := 0.0 if a < 0.17 else (0.34 if a < 0.5 else (0.67 if a < 0.84 else 1.0))
	if st <= 0.0:
		return
	var r := Rect2(art.regions.get(name, Rect2i()))
	if not r.has_area():
		return
	var o := Vector2(art.origins.get(name, Vector2i.ZERO))
	out.append([name, Rect2(foot - o, r.size), r, st])

# --- Rocks, bushes, crops -------------------------------------------------------------------------

func _shatter(wx: float, wy: float, boulder: bool) -> void:
	var f := Fx.new()
	f.kind = FX_SHATTER
	f.wx = wx
	f.wy = wy
	var n := 5 if boulder else 3
	var cy := wy - (5.0 if boulder else 0.0)
	for k in n:
		var p := _take()
		if p == null:
			break
		_sprite(p, "break/chunk/%d" % (_rng.randi() % 4), _rng.randf() < 0.5)
		var a := TAU * (k + _rng.randf_range(-0.3, 0.3)) / n
		var sp := _rng.randf_range(28.0, 62.0)
		p.wx = wx + cos(a) * 3.0
		p.wy = wy + sin(a) * 2.0 + 1.0
		p.z = (6.0 if boulder else 1.0) + _rng.randf_range(0.0, 4.0)
		p.vx = cos(a) * sp
		p.vy = sin(a) * sp * 0.55
		p.vz = _rng.randf_range(55.0, 105.0)
		p.t0 = _rng.randf_range(1.6, 2.2)
		p.visible = true
		f.parts.append(p)
	var x := _near_x(wx)
	_burst(P_CHIP, S_CHIP_STONE, 3, x, cy + 4.0, 5.0, 8, 44.0, 95.0, 0.0, 1.0)
	for k in 3:
		_emit(P_DUST, S_DUST, 6, x + _rng.randf_range(-7.0, 7.0), wy + _rng.randf_range(-1.0, 3.0), 0.0,
			_rng.randf_range(-8.0, 8.0), 0.0, _rng.randf_range(5.0, 10.0), _rng.randf_range(0.55, 0.75))
	_fx.append(f)

## Chunks: ballistic on z with a bounce, sliding to rest, then fading in 3 steps.
func _update_parts(f: Fx, dt: float) -> bool:
	var live := false
	for p in f.parts:
		if not p.used:
			continue
		if p.vz != 0.0 or p.z > 0.0:
			p.vz -= GRAV * dt
			p.z += p.vz * dt
			p.wx += p.vx * dt
			p.wy += p.vy * dt
			if p.z <= 0.0:
				p.z = 0.0
				if p.vz < -40.0:
					p.vz = -p.vz * 0.32
					p.vx *= 0.55
					p.vy *= 0.55
				else:
					p.vz = 0.0
		var left := p.t0 - f.t
		if left <= 0.0:
			_give(p)
			continue
		live = true
		p.modulate.a = 0.34 if left < 0.12 else (0.67 if left < 0.25 else 1.0)
		var pos := _local(p.wx, p.wy)
		p.position = Vector2(roundf(pos.x), roundf(pos.y))
		p.visible = _view.has_point(pos)
		var o := Vector2(0.0, -roundf(p.z))
		if o != p.off:
			p.off = o
			p.queue_redraw()
	return live

func _cut_crop(w: Work) -> void:
	var p := w.piece
	w.piece = null
	objects.set_hidden(w.tile.x, w.tile.y, false)
	var x := _near_x(w.wx)
	_burst(P_BIT, S_STALK, 2, x, w.wy, 6.0, 4, 30.0, 70.0, -w.side * 16.0, 1.0)
	if p == null:
		return
	# the cut stalks: the sprite above the cut line tips over away from the cutter and fades
	var cut := 5.0
	p.src.size.y = maxf(1.0, p.src.size.y - cut)
	p.dst.size.y = p.src.size.y
	p.position = _local(w.wx, w.wy - cut)
	p.queue_redraw()
	var f := Fx.new()
	f.kind = FX_CUT
	f.wx = w.wx
	f.wy = w.wy - cut
	f.sgn = -w.side
	f.main = p
	_fx.append(f)

func _update_cut(f: Fx) -> bool:
	var p := f.main
	var u := minf(1.0, f.t / 0.35)
	p.rotation = f.sgn * u * u * 1.25
	p.position = _local(f.wx, f.wy + u * 3.0)
	var left := 0.9 - f.t
	p.modulate.a = 0.34 if left < 0.15 else (0.67 if left < 0.3 else 1.0)
	return f.t < 0.9

# --- Buildings ------------------------------------------------------------------------------------

func _diff_buildings(c) -> void:
	var mp := MeView.is_mp(sim)
	for id in _btrack:
		if (c == null or c.building(id) == null) and (not mp or _building_gone(id)):
			_drop.append(id)
	for id in _drop:
		var b: Dictionary = _btrack[id]
		_btrack.erase(id)
		_mine_left.erase(id)
		if _rival.has(id):
			_rival.erase(id)
			if not _sees_b(b):
				continue                              # PvP fog: a rival building off my explored land falls unseen
		collapse(b)
	_drop.clear()
	var my := _my_pid()
	if c != null:                                 # null = player 0 has no colony
		for b in c.buildings:
			if not _btrack.has(b.id):
				_btrack[b.id] = b
				if mp and my != 0:
					_rival[b.id] = true
	if mp:
		for pid in range(1, sim.players.size()):   # MP-VIEW: every colony's buildings are tracked
			var pc = sim.players[pid].colony
			if pc == null:
				continue
			for b in pc.buildings:
				if not _btrack.has(b.id):
					_btrack[b.id] = b
					if pid != my:
						_rival[b.id] = true

## PvP fog (MP): rival building `b` stands on a tile I explored (its centre tile).
func _sees_b(b: Dictionary) -> bool:
	return MeView.sees_built(MeView.explore(sim, _my_pid()), int(b.x) + int(b.w) / 2, int(b.y) + int(b.h) / 2)

## MP-VIEW: building `id` is in no colony other than player 0's (player 0's was checked by the caller).
func _building_gone(id) -> bool:
	for pid in range(1, sim.players.size()):
		var pc = sim.players[pid].colony
		if pc != null and pc.building(id) != null:
			return false
	return true

## A building (sim dict: kind, x, y, w, h, done) comes down: pieces come off, then it sinks into dust.
func collapse(b: Dictionary) -> void:
	var name := ""
	if b.get("done", true):
		name = Art.building_sprite(String(b.kind))
		if TBA.SIZE.has(String(b.kind)):   # v0.2.3 transport: a dock / harbour's art faces its water
			var w = sim.world if sim != null else null
			name = TBA.key_for(String(b.kind), TBA.water_side(w, int(b.x), int(b.y), Vector2i(int(b.w), int(b.h))))
	else:
		var sz: Vector2i = Defs.bdef(String(b.kind)).size
		name = "site/%dx%d" % [sz.x, sz.y]
		if not art.regions.has(name):
			name = "site/2x2"
	if not art.regions.has(name) and String(b.kind) == "launch_pad":   # SPACE: its picture is not in the atlas
		name = "site/3x3"
	if not art.regions.has(name) and Defs.is_town_plant(String(b.kind)):   # its only picture is its level art
		name = "site/2x2"
	if not art.regions.has(name):
		return
	var r := Rect2(art.regions[name])
	var o := Vector2(art.origins[name])
	var foot := Vector2(b.x * TPX + b.w * TPX * 0.5, b.y * TPX + b.h * TPX - 1)
	_sound("building_collapse", _near_x(foot.x), foot.y, null)
	var f := Fx.new()
	f.kind = FX_COLLAPSE
	f.wx = foot.x
	f.wy = foot.y
	f.length = r.size.x
	f.leafset = 0 if Hazards.can_burn(b) else 1      # 0 = wood / thatch, 1 = stone
	var cols := clampi(int(round(r.size.x / 22.0)), 2, 4)
	var rows := clampi(int(round(r.size.y / 24.0)), 2, 4)
	var cw := ceilf(r.size.x / cols)
	var rh := ceilf(r.size.y / rows)
	var flyers := 0
	for ry in rows:
		for cx in cols:
			var sx := cx * cw
			var sy := ry * rh
			var sw := minf(cw, r.size.x - sx)
			var sh := minf(rh, r.size.y - sy)
			if sw < 1.0 or sh < 1.0:
				continue
			var p := _take()
			if p == null:
				break
			p.src = Rect2(r.position + Vector2(sx, sy), Vector2(sw, sh))
			p.dst = Rect2(Vector2(sx, sy) - o, Vector2(sw, sh))
			p.two = false
			p.wx = foot.x
			p.wy = foot.y
			p.z = 0.0
			p.vz = 0.0
			p.spin = 0.0
			# the top row sheds a few pieces first; the rest sinks from the bottom up
			if ry == 0 and flyers < 3 and _rng.randf() < 0.7:
				flyers += 1
				p.t0 = -(0.08 + 0.16 * flyers)          # negative = flyer, launched at |t0|
				p.vx = (sx + sw * 0.5 - o.x) / maxf(1.0, o.x) * _rng.randf_range(30.0, 50.0)
				p.vy = _rng.randf_range(2.0, 9.0)       # landing line, px below the foot
				p.spin = _rng.randf_range(2.5, 5.0) * (1.0 if p.vx >= 0.0 else -1.0)
			else:
				p.t0 = 0.55 + float(rows - 1 - ry) * 0.07 + _rng.randf_range(0.0, 0.08)
			p.position = _local(foot.x, foot.y)
			p.visible = true
			p.queue_redraw()
			f.parts.append(p)
	_fx.append(f)

func _update_collapse(f: Fx, dt: float) -> bool:
	var t := f.t
	var base := _local(f.wx, f.wy)
	var on := _view.grow(f.length + 64.0).has_point(base)
	for p in f.parts:
		if not p.used:
			continue
		if p.position != base:
			p.position = base
		if p.visible != on:
			p.visible = on
		if p.t0 < 0.0:
			# flyer: pops off, tumbles, lands in front of the building (quarter-turn snap), fades.
			# z = state (0 waiting, 1 flying, 2 landed), vz = screen-y speed, vy = landing line below the foot
			if t >= -p.t0:
				if p.z == 0.0:
					p.z = 1.0
					p.vz = -_rng.randf_range(50.0, 80.0)
				if p.z == 1.0:
					p.vz += GRAV * dt
					p.off.x += p.vx * dt
					p.off.y += p.vz * dt
					p.rot += p.spin * dt
					var bottom := p.dst.position.y + p.dst.size.y + p.off.y
					if p.vz > 0.0 and bottom >= p.vy:
						p.off.y = p.vy - (p.dst.position.y + p.dst.size.y)
						p.z = 2.0
						p.rot = snappedf(p.rot, PI * 0.5)
						_burst(P_CHIP, S_SPLINTER if f.leafset == 0 else S_CHIP_STONE, 2, _near_x(f.wx) + p.dst.get_center().x + p.off.x,
							f.wy + p.vy, 2.0, 2, 20.0, 40.0, 0.0, 0.7)
				var a := (2.1 - t) / 0.3
				_fade(p, a)
				p.queue_redraw()
			else:
				var j0 := roundf(sin(t * 60.0 + p.src.position.x) * minf(1.0, t * 3.0))
				if p.off.x != j0:
					p.off.x = j0
					p.queue_redraw()
		elif t < p.t0:
			# shaking before it goes
			var j := roundf(sin(t * 58.0 + p.src.position.x * 0.3) * minf(1.0, t * 3.0))
			if p.off.x != j:
				p.off.x = j
				p.queue_redraw()
		else:
			# sinking: falls with gravity, rows below the foot line are cut off (crumbles into the ground)
			var u := t - p.t0
			var dy := 0.5 * 420.0 * u * u
			var o2 := Vector2(roundf(sin(t * 40.0 + p.src.position.y) * 0.6), roundf(dy))
			if o2 != p.off:
				p.off = o2
				p.crop = maxf(0.0, p.dst.position.y + p.dst.size.y + o2.y)
				p.queue_redraw()
	if f.stage == 0 and t >= 0.45:
		f.stage = 1
		_collapse_dust(f)
	if f.stage == 1 and t >= 0.85:
		f.stage = 2
		var a := _take()
		if a != null:
			_sprite(a, "break/rubble/" + ("stone" if f.leafset == 1 else "wood"), _rng.randf() < 0.5)
			a.wx = f.wx
			a.wy = f.wy
			a.modulate.a = 0.0
			a.visible = true
			f.aux = a
	if f.aux != null:
		f.aux.position = base
		f.aux.visible = on
		var a2 := minf((t - 0.85) / 0.4, (3.4 - t) / 0.4)
		_fade(f.aux, a2)
	if t >= 1.9:
		for p in f.parts:
			if p.used and p.t0 >= 0.0:
				_give(p)
	if t >= 2.15:
		for p in f.parts:
			if p.used:
				_give(p)
	return t < 3.45

func _collapse_dust(f: Fx) -> void:
	var x := _near_x(f.wx)
	var half := f.length * 0.5
	var n := clampi(int(f.length / 7.0), 6, 14)
	for k in n:
		var q := -half + f.length * (k + 0.5) / n
		_emit(P_DUST, S_DUST, 6, x + q + _rng.randf_range(-3.0, 3.0), f.wy + _rng.randf_range(-6.0, 3.0), 0.0,
			signf(q) * _rng.randf_range(4.0, 14.0), _rng.randf_range(-3.0, 4.0), _rng.randf_range(6.0, 16.0),
			_rng.randf_range(0.7, 1.05))
		if k % 2 == 0:
			_emit(P_DUST, S_DUST, 6, x + q * 0.7, f.wy - _rng.randf_range(10.0, 26.0), 0.0,
				signf(q) * 6.0, 0.0, _rng.randf_range(8.0, 14.0), _rng.randf_range(0.8, 1.1))
	var bits := S_SPLINTER if f.leafset == 0 else S_CHIP_STONE
	var nb := 2 if f.leafset == 0 else 3
	_burst(P_BIT, bits, nb, x, f.wy - 4.0, 10.0, 10, half * 1.2 + 20.0, 90.0, 0.0, 1.1)
	if f.leafset == 0:
		_burst(P_BIT, S_STRAW, 1, x, f.wy - 8.0, 16.0, 4, half + 10.0, 70.0, 0.0, 1.0)

## A mine's deposit just ran out: the ore pile crumbles.
func _crumble_pile(b: Dictionary) -> void:
	var foot := Vector2(b.x * TPX + b.w * TPX * 0.5, b.y * TPX + b.h * TPX - 1)
	var at := foot + Vector2(Industry.MINE_PILE)
	_shatter(at.x, at.y, false)

# --- Creatures and colonists ----------------------------------------------------------------------

func _diff_creatures() -> void:
	for id in _ctrack:
		if sim.creatures.by_id(id) == null:
			_drop.append(id)
	for id in _drop:
		var cr: Dictionary = _ctrack[id]
		_ctrack.erase(id)
		var left: bool = _cleft.get(id, int(id) % 2 == 0)
		_cleft.erase(id)
		if int(cr.get("hp", 1)) <= 0:
			var stalker: bool = cr.k == Defs.Creature.STALKER
			knock_down("stalker/idle" if stalker else "sheep/idle", float(cr.x) / SUB_PER_PX, float(cr.y) / SUB_PER_PX, left)
			_sound("creature_down", _near_x(float(cr.x) / SUB_PER_PX), float(cr.y) / SUB_PER_PX, null)
	_drop.clear()
	for cr in sim.creatures.list:
		if not _ctrack.has(cr.id):
			_ctrack[cr.id] = cr

func _diff_agents(c) -> void:
	var cur := {}
	if c != null:
		for a in c.agents:
			cur[a.id] = true
	var mp := MeView.is_mp(sim)
	if mp:
		for pid in range(1, sim.players.size()):   # MP-VIEW: a colonist of any colony is still alive
			var pc = sim.players[pid].colony
			if pc == null:
				continue
			for a in pc.agents:
				cur[a.id] = true
	for id in _atrack:
		if not cur.has(id):
			_drop.append(id)
	for id in _drop:
		var a: Dictionary = _atrack[id]
		_atrack.erase(id)
		var seen := true
		if _rival.has(id):                        # PvP fog: a rival colonist falls visibly only in my live vision
			_rival.erase(id)
			seen = MeView.sees_live(MeView.explore(sim, _my_pid()), int(a.x) / Defs.SUB, int(a.y) / Defs.SUB)
		if seen and int(a.get("hp", 1)) <= 0:
			knock_down("colonist/idle", float(a.x) / SUB_PER_PX, float(a.y) / SUB_PER_PX, int(id) % 2 == 0)
			_sound("colonist_down", _near_x(float(a.x) / SUB_PER_PX), float(a.y) / SUB_PER_PX, null)
	_drop.clear()
	var my := _my_pid()
	if c != null:
		for a in c.agents:
			if not _atrack.has(a.id):
				_atrack[a.id] = a
				if mp and my != 0:
					_rival[a.id] = true
	if mp:
		for pid in range(1, sim.players.size()):
			var pc = sim.players[pid].colony
			if pc == null:
				continue
			for a in pc.agents:
				if not _atrack.has(a.id):
					_atrack[a.id] = a
					if pid != my:
						_rival[a.id] = true

## PvP fog: re-mark which tracked ids are a rival's after `me` changed (rare: main pushes me once).
func _reflag(my: int) -> void:
	_rival_me = my
	_rival.clear()
	for pid in sim.players.size():
		if pid == my:
			continue
		var c = sim.players[pid].colony
		if c == null:
			continue
		for b in c.buildings:
			_rival[b.id] = true
		for a in c.agents:
			_rival[a.id] = true

func _track_all() -> void:
	var mp := MeView.is_mp(sim)
	var my := _my_pid()
	_rival_me = my
	_track_colony(sim.colony, mp and my != 0)
	if mp:
		for pid in range(1, sim.players.size()):   # MP-VIEW: every colony
			_track_colony(sim.players[pid].colony, pid != my)
	for cr in sim.creatures.list:
		_ctrack[cr.id] = cr

func _track_colony(c, rival := false) -> void:
	if c == null:
		return
	for b in c.buildings:
		_btrack[b.id] = b
		if rival:
			_rival[b.id] = true
		if b.kind == "mine":
			_mine_left[b.id] = c.deposit_left(int(b.get("dep", -1)))
	for a in c.agents:
		_atrack[a.id] = a
		if rival:
			_rival[a.id] = true

## Something living falls over (away from the hero), lies a moment, then fades. `anim` = "<kind>/<anim>".
func knock_down(anim: String, wx: float, wy: float, left: bool) -> void:
	var a: Dictionary = art.anims.get(anim, {})
	if a.is_empty():
		return
	var fr: String = (a.frames as PackedStringArray)[0]
	var p := _take()
	if p == null:
		return
	_sprite(p, fr, left)
	var f := Fx.new()
	f.kind = FX_DOWN
	f.wx = fposmod(roundf(wx), WPX)
	f.wy = roundf(wy)
	var hx := _wrap_dx(f.wx - float(MeView.hero_x(sim, _my_pid())) / SUB_PER_PX) if sim != null else 1.0   # away from MY hero
	f.sgn = 1.0 if hx >= 0.0 else -1.0
	f.main = p
	p.position = _local(f.wx, f.wy)
	p.visible = true
	_fx.append(f)

func _update_down(f: Fx) -> bool:
	var p := f.main
	var t := f.t
	var u := 0.0
	if t < 0.32:
		var v := t / 0.32
		u = v * v
	elif t < 0.55:
		var v2 := (t - 0.32) / 0.23
		u = 1.0 - 0.12 * sin(PI * v2)
	else:
		u = 1.0
	var ro := f.sgn * u * PI * 0.5
	if p.rotation != ro:
		p.rotation = ro
	var pos := _local(f.wx, f.wy)
	if p.position != pos:
		p.position = pos
	var vis := _view.has_point(pos)
	if p.visible != vis:
		p.visible = vis
	if f.stage == 0 and t >= 0.32:
		f.stage = 1
		var x := _near_x(f.wx)
		_emit(P_DUST, S_DUST, 6, x + f.sgn * 6.0, f.wy + 1.0, 0.0, f.sgn * 8.0, 0.0, 6.0, 0.6)
		_emit(P_DUST, S_DUST, 6, x + f.sgn * 12.0, f.wy, 0.0, f.sgn * 10.0, 0.0, 5.0, 0.55)
	var left := 2.0 - t
	p.modulate.a = 0.0 if left <= 0.0 else (0.34 if left < 0.2 else (0.67 if left < 0.45 else 1.0))
	return t < 2.0

# --- Effects loop ---------------------------------------------------------------------------------

func _update_fx(dt: float) -> void:
	var i := 0
	while i < _fx.size():
		var f: Fx = _fx[i]
		f.t += dt
		var live := true
		match f.kind:
			FX_FALL:
				live = _update_fall(f, dt)
			FX_SHATTER:
				live = _update_parts(f, dt)
			FX_COLLAPSE:
				live = _update_collapse(f, dt)
			FX_DOWN:
				live = _update_down(f)
			FX_CUT:
				live = _update_cut(f)
		if live:
			i += 1
		else:
			_free_fx(f)
			_fx.remove_at(i)

func _free_fx(f: Fx) -> void:
	if f.main != null:
		_give(f.main)
		f.main = null
	if f.aux != null:
		_give(f.aux)
		f.aux = null
	for p in f.parts:
		if p.used:
			_give(p)
	if f.hid and objects != null:
		objects.set_hidden(f.tile.x, f.tile.y, false)
		f.hid = false
	if f.handle != 0:
		_handles.erase(f.handle)
	if f.kind == FX_FALL and f.stage == 0:
		f.stage = 1
		felled.emit(f.tile, 0)     # it never landed (reset, released early): its tile's trunk pile may show now

# --- Hauling-lane API -----------------------------------------------------------------------------

## Fell the tree drawn at `tile` (whatever the tile holds now) toward `dir`. Returns a handle (0 = no room).
func fell(tile: Vector2i, dir: Vector2) -> int:
	if objects == null:
		return 0
	var sp: Array = objects.object_sprite(tile.x, tile.y, T.FOREST)
	if sp.is_empty():
		return 0
	var p := _take()
	if p == null:
		return 0
	_sprite(p, sp[0], sp[2])
	var foot: Vector2 = sp[1]
	var wx := posmod(tile.x, Defs.WORLD_W) * TPX + foot.x
	var wy := tile.y * TPX + foot.y
	var hid := false
	if sim != null and sim.world.tile(tile.x, tile.y) == T.FOREST and not objects.is_hidden(tile.x, tile.y):
		objects.set_hidden(tile.x, tile.y, true)
		hid = true
	p.position = _local(wx, wy)
	p.visible = true
	return _start_fall(p, Vector2i(posmod(tile.x, Defs.WORLD_W), tile.y), wx, wy, dir, _leaves(String(sp[0])), hid)

func keep(handle: int) -> void:
	var f: Fx = _handles.get(handle)
	if f != null:
		f.kept = true

func to_logs(handle: int) -> void:
	var f: Fx = _handles.get(handle)
	if f != null:
		f.logs = true

func release(handle: int) -> void:
	var f: Fx = _handles.get(handle)
	if f != null and not f.gone:
		f.gone = true
		f.kept = false

func handle_at(tile: Vector2i) -> int:
	var k := Vector2i(posmod(tile.x, Defs.WORLD_W), tile.y)
	for h in _handles:
		var f: Fx = _handles[h]
		if f.tile == k and not f.gone:
			return h
	return 0

func is_live(handle: int) -> bool:
	return _handles.has(handle)

## Scripts / screenshots: pretend a worker at world px `who` is on tile `key` with `progress` 0..1 this tick.
func debug_work(key: int, progress: float, who: Vector2) -> void:
	if sim == null:
		return
	_mark(key, progress, -1.0, int(who.x * SUB_PER_PX), int(who.y * SUB_PER_PX), int(sim.tick))

# --- Pools ----------------------------------------------------------------------------------------

## 3-step alpha (pixel art fades in steps), written only when it changes.
static func _fade(p: Piece, a: float) -> void:
	var st := 0.0 if a <= 0.0 else (0.34 if a < 0.34 else (0.67 if a < 0.67 else 1.0))
	if p.modulate.a != st:
		p.modulate.a = st

func _take() -> Piece:
	if _free.is_empty():
		dropped += 1
		return null
	var p: Piece = _free.pop_back()
	p.used = true
	p.visible = true
	peak_pieces = maxi(peak_pieces, PIECE_CAP - _free.size())
	return p

func _give(p: Piece) -> void:
	if not p.used:
		return
	p.used = false
	p.visible = false
	p.rotation = 0.0
	p.scale = Vector2.ONE
	p.skew = 0.0
	p.modulate.a = 1.0
	p.two = false
	p.a2 = 1.0
	p.off = Vector2.ZERO
	p.rot = 0.0
	p.crop = 0.0
	p.z = 0.0
	p.vx = 0.0
	p.vy = 0.0
	p.vz = 0.0
	p.spin = 0.0
	_free.append(p)

## Piece draws sprite `name` with its foot at the node (flip mirrors around the foot). `lift` draws it that
## many px lower than the node (the node sorts higher up).
func _sprite(p: Piece, name: String, flip: bool, lift: float = 0.0) -> void:
	var r := Rect2(art.regions.get(name, Rect2i()))
	var o := Vector2(art.origins.get(name, Vector2i.ZERO))
	p.src = r
	p.dst = ObjectLayer.dst_rect(Vector2(0.0, lift), o, r.size, flip)
	p.two = false
	p.queue_redraw()

func _overlay(p: Piece, name: String, flip: bool) -> void:
	var r := Rect2(art.regions.get(name, Rect2i()))
	var o := Vector2(art.origins.get(name, Vector2i.ZERO))
	p.src2 = r
	p.dst2 = ObjectLayer.dst_rect(Vector2.ZERO, o, r.size, flip)
	p.two = true
	p.a2 = 1.0
	p.queue_redraw()

# --- Particles ------------------------------------------------------------------------------------

## x is unwrapped near the camera (use _near_x), y the ground line, z the height above it.
func _emit(ty: int, spr: int, nfr: int, x: float, y: float, z: float, vx: float, vy: float, vz: float, life: float) -> void:
	if _n >= PART_CAP:
		dropped += 1
		return
	var i := _n
	_n += 1
	_p[i] = Vector3(x, y, z)
	_v[i] = Vector3(vx, vy, vz)
	_age[i] = 0.0
	_life[i] = life
	_ph[i] = _rng.randf() * 4.0
	_ty[i] = ty
	if ty == P_LEAF or ty == P_DUST:
		_sp[i] = spr
		_nf[i] = nfr
	else:
		_sp[i] = spr + _rng.randi() % maxi(1, nfr)
		_nf[i] = 1
	peak_particles = maxi(peak_particles, _n)

## n bits of a set (nvar variants) from (x, y, z): random directions at up to `spread` px/s, `up` px/s upward.
func _burst(ty: int, spr: int, nvar: int, x: float, y: float, z: float, n: int, spread: float, up: float, bias: float, life: float) -> void:
	for k in n:
		var a := _rng.randf_range(-PI, PI)
		var sp := _rng.randf_range(0.35, 1.0) * spread
		_emit(ty, spr, nvar, x, y, z, cos(a) * sp + bias, sin(a) * sp * 0.5, _rng.randf_range(0.5, 1.0) * up,
			life * _rng.randf_range(0.8, 1.25))

func _update_particles(dt: float) -> void:
	var i := 0
	var g := GRAV * dt
	while i < _n:
		var a := _age[i] + dt
		if a >= _life[i]:
			_n -= 1
			if i != _n:
				_p[i] = _p[_n]; _v[i] = _v[_n]
				_age[i] = _age[_n]; _life[i] = _life[_n]; _ph[i] = _ph[_n]
				_sp[i] = _sp[_n]; _nf[i] = _nf[_n]; _ty[i] = _ty[_n]
			continue
		_age[i] = a
		var ty := _ty[i]
		var q := _p[i]
		var v := _v[i]
		if ty == P_DUST:
			q += v * dt
			v.x *= 0.94
		elif ty == P_LEAF:
			if q.z <= 0.0:
				i += 1
				continue
			v.z = maxf(v.z - 70.0 * dt, -20.0)
			q.z = maxf(0.0, q.z + v.z * dt)
			q.x += (v.x + sin(a * 5.0 + _ph[i]) * 12.0) * dt
			q.y += v.y * dt
			v.x *= 0.985
		else:
			if q.z <= 0.0 and v.z <= 0.0:
				i += 1
				continue
			v.z -= g
			q += v * dt
			if q.z <= 0.0:
				q.z = 0.0
				if v.z < -45.0 and ty == P_BIT:
					v = Vector3(v.x * 0.6, v.y * 0.6, -v.z * 0.4)
				elif v.z < -60.0:
					v = Vector3(v.x * 0.5, v.y * 0.5, -v.z * 0.25)
				else:
					v.z = 0.0
		_p[i] = q
		_v[i] = v
		i += 1

func _draw() -> void:
	var r := Rect2(_view.position + _origin, _view.size)
	var x0 := r.position.x
	var y0 := r.position.y
	var x1 := r.end.x
	var y1 := r.end.y
	for i in _n:
		var q := _p[i]
		var x := q.x
		var y := q.y - q.z
		if x < x0 or x > x1 or y < y0 or y > y1:
			continue
		var f := _sp[i]
		var nf := _nf[i]
		var ty := _ty[i]
		if nf > 1:
			if ty == P_DUST:
				f += mini(nf - 1, int(_age[i] / _life[i] * nf))
			elif q.z > 0.0:
				f += int(_age[i] * 8.0 + _ph[i]) % nf
		var src: Rect2 = _psrc[f]
		var al := 1.0
		if ty != P_DUST:
			var left := _life[i] - _age[i]
			al = 0.34 if left < 0.1 else (0.67 if left < 0.22 else 1.0)
		draw_texture_rect_region(atlas, Rect2(Vector2(roundf(x), roundf(y)) - _poff[f], src.size), src, Color(1, 1, 1, al))
