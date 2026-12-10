extends RefCounted
## Lane mp-fog (PvP fog, second pass): what a rival changed in the shared world stays hidden until I explore there.
## a. a rival footprint (its dirt) draws as the generated terrain on land I have not explored, as dirt once explored;
## b. each owner sees their own footprint as dirt; c. N = 1 draws the world's own chunk (no fog view at all);
## d. an ore decal under a rival footprint on unexplored land still draws (no tell-tale gap), hidden once explored;
## e. the map: a rival campfire's light only where explored, a rival colonist only inside live vision;
## f. ambience: a rival campfire / burning building is heard only where explored; g. a rival's building hammer is
## heard only inside live vision. Mine are always drawn and heard.

const Sim = preload("res://sim/sim.gd")
const Defs = preload("res://sim/defs.gd")
const Explore = preload("res://sim/explore.gd")
const MeView = preload("res://game/me_view.gd")
const MapView = preload("res://game/map_view.gd")
const ChunkRenderer = preload("res://game/chunk_renderer.gd")
const ObjectLayer = preload("res://game/object_layer.gd")
const Ambience = preload("res://game/audio/ambience.gd")
const SfxEvents = preload("res://game/audio/sfx_events.gd")
const SEED := 4242
const RING_X: Array[int] = [1, 1, 0, -1, -1, -1, 0, 1]
const RING_Y: Array[int] = [0, 1, 1, 1, 0, -1, -1, -1]

class Recorder extends RefCounted:
	var circles: Array = []
	var rects: Array = []
	var polys := 0
	var xforms: Array = []
	func draw_circle(p: Vector2, _r: float, _c: Color, _f := true, _w := -1.0, _aa := false) -> void:
		circles.append(p)
	func draw_rect(rect: Rect2, _c: Color, _f := true, _w := -1.0, _aa := false) -> void:
		rects.append(rect)
	func draw_colored_polygon(_pts, _c: Color, _uvs = null, _tex = null) -> void:
		polys += 1
	func draw_polyline(_pts, _c: Color, _w := -1.0, _aa := false) -> void:
		pass
	func draw_set_transform(p: Vector2, _rot := 0.0, _s := Vector2.ONE) -> void:
		xforms.append(p)
	func draw_texture_rect_region(_tex, _rect: Rect2, _src: Rect2, _m := Color.WHITE, _tr := false, _clip := true) -> void:
		pass
	func draw_string(_font, _pos: Vector2, _text: String, _a = 0, _w := -1.0, _fs := 16, _m := Color.WHITE, _j = 3, _d = 0, _o = 0) -> void:
		pass
	func draw_string_outline(_font, _pos: Vector2, _text: String, _a = 0, _w := -1.0, _fs := 16, _sz := 1, _m := Color.WHITE, _j = 3, _d = 0, _o = 0) -> void:
		pass

class FakeView extends RefCounted:
	var ppt := 2.0
	var regions = null
	var me := 0
	func tile_pos_to_screen(tx: float, ty: float) -> Vector2:
		return Vector2(tx * ppt, ty * ppt)

## sfx_events._say_at maps sub-tile positions through main.break_fx._local: identity here.
class FakeFx extends RefCounted:
	func _local(x: float, y: float) -> Vector2:
		return Vector2(x, y)

class FakeMain extends RefCounted:
	var break_fx := FakeFx.new()

## Stands in for game/audio/sfx.gd: every positional sound "starts" (so sfx_events counts it in `heard`).
class FakeSfx extends Node:
	var calls := 0
	func play_at(_id: String, _local: Vector2, _group := "") -> bool:
		calls += 1
		return true

static func _solo():
	var s = Sim.new()
	s.new_game(SEED)
	return s

## Two players, player 1 landed far (~400 tiles) from player 0, so neither has seen the other.
static func _duo(t) -> Variant:
	var s = _solo()
	var h: Vector2i = s.players[0].colony.home
	var p = s.add_player("Sam", "", 1, s.find_landing(posmod(h.x + 400, Defs.WORLD_W), h.y))
	t.check(p != null and s.players.size() == 2, "second player landed far away")
	return s if p != null else null

## Test poke: mark tile (tx, ty) explored (and live when `live`) in explore `ex`, the way the sim's vision would.
static func _see(ex, tx: int, ty: int, live: bool) -> void:
	var cx := posmod(tx, Defs.WORLD_W) / Explore.CELL
	var cy := ty / Explore.CELL
	var ck := Explore.chunk_of_cell(cx, cy)
	ex.masks[ck] = Explore._mask(ex.masks.get(ck, 0)) | Explore.cell_bit(cx, cy)
	if live:
		ex.counts[Explore.cell_key(cx, cy)] = 1
	ex.version += 1

## A campfire site for player `pid` near its home, placed the way the sim places it (place_checked: dirt under the
## footprint, so World._diff_by_chunk records the change). Skips ground that already reads as dirt. Null if none fit.
static func _camp(s, pid: int, salt := 0) -> Variant:
	var h: Vector2i = s.players[pid].colony.home
	for r in range(3, 18):
		for i in 16:
			var a := (i + salt) % 16
			var x := posmod(h.x + r * RING_X[a % 8] + a / 8, Defs.WORLD_W)
			var y: int = h.y + r * RING_Y[a % 8]
			var now: int = s.world.tile(x, y)
			var base: int = s.world.base_tile(x, y)
			if now == Defs.Terrain.DIRT or base == Defs.Terrain.DIRT:
				continue
			if s.placement_error_for("campfire", x, y, pid) != "":
				continue
			s._enter_player(s.players[pid])
			var id: int = s.colony.place_checked("campfire", x, y)
			s._enter_player(s.players[0])
			return s.players[pid].colony.building(id)
	return null

## A ChunkRenderer looking at the shared world as player `me` (not in the tree: no streaming, no drawing).
static func _renderer(s, me: int):
	var cr = ChunkRenderer.new()
	cr.world = s.world
	cr._sim = s
	cr._pn = s.players.size()
	cr.colony = s.players[me].colony
	cr.me = me
	cr._colony_world = s.world
	return cr

## The terrain byte renderer `cr` draws at tile (x, y) (its view_chunk, the bytes terrain and objects read).
static func _view_tile(cr, x: int, y: int) -> int:
	var n := Defs.CHUNK_SIZE
	var wx := posmod(x, Defs.WORLD_W)
	var c: PackedByteArray = cr.view_chunk(wx / n, y / n)
	return c[(y % n) * n + wx % n]

## A colonist stub standing on tile (tx, ty), outdoors, added to `col` (only what the map's dot loop reads).
static func _person(col, tx: int, ty: int, id: int) -> Dictionary:
	var a := {"id": id, "x": tx * Defs.SUB + Defs.SUB / 2, "y": ty * Defs.SUB + Defs.SUB / 2, "inside": false, "down": false}
	col.agents.append(a)
	return a

## The rect MapView.draw_marks draws for colonist `a` (same arithmetic as its dot loop).
static func _dot(v, a: Dictionary) -> Rect2:
	var p: Vector2 = v.tile_pos_to_screen(int(a.x) / float(Defs.SUB), int(a.y) / float(Defs.SUB))
	var d := maxf(2.0, float(v.ppt) * 0.8)
	return Rect2(p - Vector2(d, d) * 0.5, Vector2(d, d))

## The light circle centre MapView.draw_marks uses for campfire `b`.
static func _fire_at(v, b) -> Vector2:
	return v.tile_pos_to_screen(int(b.x) + 0.5, int(b.y) + 0.5)

static func _centre(b) -> Vector2i:
	return Vector2i(int(b.x) + int(b.get("w", 1)) / 2, int(b.y) + int(b.get("h", 1)) / 2)

## A deposit tile in a chunk near `near` that explore `ex` has not explored and no footprint covers.
## Returns [chunk Vector2i, tile Vector2i (as the deposit stores it), deposit kind] or [] if none in reach.
static func _find_ore(s, ex, near: Vector2i) -> Array:
	var n := Defs.CHUNK_SIZE
	var wc := Defs.WORLD_W / n
	for r in range(0, 9):
		for dy in range(-r, r + 1):
			for dx in range(-r, r + 1):
				if maxi(absi(dx), absi(dy)) != r:
					continue
				var kx := posmod(near.x / n + dx, wc)
				var ky := near.y / n + dy
				if ky < 0 or ky >= Defs.WORLD_HEIGHT_CHUNKS:
					continue
				for d in s.world.deposits_in_rect(kx * n, ky * n, n, n):
					for tt in d.tiles:
						var p: Vector2i = tt
						var lx := posmod(p.x - kx * n, Defs.WORLD_W)
						var ly := p.y - ky * n
						if lx >= n or ly < 0 or ly >= n:
							continue
						var tk := p.y * Defs.WORLD_W + posmod(p.x, Defs.WORLD_W)
						if s.world.blocked.has(tk) or ex.is_explored(p.x, p.y):
							continue
						return [Vector2i(kx, ky), p, int(d.kind)]
	return []

static func _has_ore(items: Array, p: Vector2i) -> bool:
	for it in items:
		if int(it[1]) == p.x and int(it[2]) == p.y:
			return true
	return false

# --- a. a rival footprint is hidden in my terrain until I explore there ---------------------------------------------

func test_mp_view_fog2_a_rival_footprint_hidden(t) -> void:
	var s = _duo(t)
	if s == null:
		return
	var b = _camp(s, 1)
	t.check(b != null, "a: player 1 placed a campfire site near its home")
	if b == null:
		return
	var x := int(b.x)
	var y := int(b.y)
	var base: int = s.world.base_tile(x, y)
	var now: int = s.world.tile(x, y)
	t.check(now == Defs.Terrain.DIRT and base != Defs.Terrain.DIRT,
		"a: setup: the rival footprint turned generated terrain %d into dirt (world now %d)" % [base, now])
	var ex = s.players[0].explore
	t.check(not ex.is_explored(x, y), "a: setup: the rival campfire tile starts outside player 0's explore")
	var cr = _renderer(s, 0)
	var ol = ObjectLayer.new()
	cr.objects = ol
	cr._fog_bind()
	t.check(cr._fog_ex == ex, "a: in MP the renderer binds MY explore (player 0's)")
	t.check(ol.fog == cr, "a: in MP the object layer reads terrain through the renderer's fog view")
	var got := _view_tile(cr, x, y)
	t.check(got == base, "a: unexplored rival footprint draws generated terrain %d, not dirt (drew %d)" % [base, got])
	t.check(int(s.world.tile(x, y)) == Defs.Terrain.DIRT, "a: the fog view is read-only: the world still holds the dirt")
	_see(ex, x, y, false)
	got = _view_tile(cr, x, y)
	t.check(got == Defs.Terrain.DIRT, "a: once explored the rival footprint draws as dirt (drew %d)" % got)
	cr.objects = null
	ol.free()
	cr.free()

# --- b. each owner sees their own footprint -------------------------------------------------------------------------

func test_mp_view_fog2_b_owner_sees_own_footprint(t) -> void:
	var s = _duo(t)
	if s == null:
		return
	var b0 = _camp(s, 0)
	var b1 = _camp(s, 1)
	t.check(b0 != null and b1 != null, "b: both players placed a campfire site near home")
	if b0 == null or b1 == null:
		return
	var p0 := Vector2i(int(b0.x), int(b0.y))
	var p1 := Vector2i(int(b1.x), int(b1.y))
	t.check(s.players[0].explore.is_explored(p0.x, p0.y), "b: setup: player 0 has explored its own campfire tile")
	t.check(s.players[1].explore.is_explored(p1.x, p1.y), "b: setup: player 1 has explored its own campfire tile")
	var cr0 = _renderer(s, 0)
	cr0._fog_bind()
	var cr1 = _renderer(s, 1)
	cr1._fog_bind()
	t.check(cr1._fog_ex == s.players[1].explore, "b: me=1: the renderer binds player 1's explore")
	var got := _view_tile(cr0, p0.x, p0.y)
	t.check(got == Defs.Terrain.DIRT, "b: me=0: my own footprint draws as dirt (drew %d)" % got)
	got = _view_tile(cr1, p1.x, p1.y)
	t.check(got == Defs.Terrain.DIRT, "b: me=1: my own footprint draws as dirt (drew %d)" % got)
	var base0: int = s.world.base_tile(p0.x, p0.y)
	got = _view_tile(cr1, p0.x, p0.y)
	t.check(got == base0, "b: me=1: player 0's footprint (unexplored by me) draws generated terrain %d (drew %d)" % [base0, got])
	var base1: int = s.world.base_tile(p1.x, p1.y)
	got = _view_tile(cr0, p1.x, p1.y)
	t.check(got == base1, "b: me=0: player 1's footprint (unexplored by me) draws generated terrain %d (drew %d)" % [base1, got])
	cr0.free()
	cr1.free()

# --- c. N = 1: no fog view, the world's own chunk -------------------------------------------------------------------

func test_mp_view_fog2_c_solo_draws_world(t) -> void:
	var s = _solo()
	t.check(not MeView.is_mp(s), "c: setup: one player is not MP")
	var b = _camp(s, 0)
	t.check(b != null, "c: placed a campfire site near home")
	# A world change far outside my explore: N = 1 has no rival, so it draws as the world holds it.
	var h: Vector2i = s.players[0].colony.home
	var fx := posmod(h.x + 300, Defs.WORLD_W)
	var fy := h.y
	var far_base: int = s.world.base_tile(fx, fy)
	var far_new: int = Defs.Terrain.DIRT if far_base != Defs.Terrain.DIRT else Defs.Terrain.GRAVEL
	s.world.set_tile(fx, fy, far_new)
	t.check(not s.players[0].explore.is_explored(fx, fy), "c: setup: the far change is outside my explore")
	var cr = _renderer(s, 0)
	t.check(int(cr._pn) == 1, "c: setup: the renderer sees one player")
	var ol = ObjectLayer.new()
	cr.objects = ol
	cr._fog_bind()
	t.check(cr._fog_ex == null, "c: N=1 binds no fog explore")
	t.check(ol.fog == null, "c: N=1 object layer reads the world directly (no fog view)")
	var got := _view_tile(cr, fx, fy)
	t.check(got == far_new, "c: N=1 draws the world's tile %d even where unexplored (drew %d)" % [far_new, got])
	var n := Defs.CHUNK_SIZE
	var same: bool = cr.view_chunk(fx / n, fy / n) == s.world.get_chunk(fx / n, fy / n)
	t.check(same, "c: N=1 view_chunk returns the world's own chunk bytes")
	if b != null:
		got = _view_tile(cr, int(b.x), int(b.y))
		t.check(got == Defs.Terrain.DIRT, "c: N=1 my footprint draws as dirt (drew %d)" % got)
	cr.objects = null
	ol.free()
	cr.free()

# --- d. ore decals under a rival footprint --------------------------------------------------------------------------

func test_mp_view_fog2_d_ore_under_hidden_footprint(t) -> void:
	var s = _duo(t)
	if s == null:
		return
	var ex = s.players[0].explore
	var c1 = s.players[1].colony
	var found := _find_ore(s, ex, c1.home)
	t.check(not found.is_empty(), "d: setup: an ore deposit tile near player 1, unexplored by player 0 (searched +-8 chunks)")
	if found.is_empty():
		return
	var k: Vector2i = found[0]
	var p: Vector2i = found[1]
	var tk := p.y * Defs.WORLD_W + posmod(p.x, Defs.WORLD_W)
	t.check(c1.buildings.size() > 0, "d: setup: player 1 has a building")
	if c1.buildings.is_empty():
		return
	var bid: int = int(c1.buildings[0].id)
	var cr = _renderer(s, 0)
	cr._fog_bind()
	var g = ChunkRenderer.Ground.new()
	var items: Array = cr._deposit_items(k, g)
	t.check(_has_ore(items, p), "d: setup: the ore decal draws before any footprint")
	# Stands in for a rival footprint on the ore tile (World.blocked: tile -> building id of any colony).
	s.world.blocked[tk] = bid
	items = cr._deposit_items(k, g)
	t.check(int(g.fog_hits) >= 1, "d: the rival footprint on unexplored land counts as a fog hit (fog_hits %d)" % int(g.fog_hits))
	t.check(_has_ore(items, p), "d: unexplored: the ore decal still draws under the rival footprint (no gap gives it away)")
	_see(ex, p.x, p.y, false)
	items = cr._deposit_items(k, g)
	t.check(int(g.fog_hits) == 0, "d: explored: no fog hits (fog_hits %d)" % int(g.fog_hits))
	t.check(int(g.blocked_hits) >= 1, "d: explored: the footprint counts as blocked (blocked_hits %d)" % int(g.blocked_hits))
	t.check(not _has_ore(items, p), "d: explored: the footprint hides the ore decal")
	# N = 1 path (no fog explore bound): a footprint always hides the decal, as before.
	ex.masks.clear()
	ex.version += 1
	cr._pn = 1
	cr._fog_bind()
	t.check(cr._fog_ex == null, "d: setup: one-player binding has no fog explore")
	items = cr._deposit_items(k, g)
	t.check(not _has_ore(items, p) and int(g.fog_hits) == 0, "d: N=1: the footprint hides the ore decal even where unexplored")
	s.world.blocked.erase(tk)
	g.free()
	cr.free()

# --- e. the map: a rival's campfire light and colonists -------------------------------------------------------------

func test_mp_view_fog2_e_map_rival_fire_and_people(t) -> void:
	var s = _duo(t)
	if s == null:
		return
	var c0 = s.players[0].colony
	var c1 = s.players[1].colony
	var b0 = _camp(s, 0)
	var b1 = _camp(s, 1)
	t.check(b0 != null and b1 != null, "e: both players placed a campfire near home")
	if b0 == null or b1 == null:
		return
	b0["done"] = true
	b1["done"] = true
	var a0 := _person(c0, int(b0.x), int(b0.y), 900001)
	var a1 := _person(c1, int(b1.x), int(b1.y), 900002)
	var ex0 = s.players[0].explore
	var v := FakeView.new()
	v.me = 0
	var o := Recorder.new()
	MapView.draw_marks(o, v, s, 0)
	t.check(not o.circles.has(_fire_at(v, b1)), "e: me=0: the rival campfire's light is hidden on land I have not explored")
	t.check(o.circles.has(_fire_at(v, b0)), "e: me=0: my campfire's light draws")
	t.check(not o.rects.has(_dot(v, a1)), "e: me=0: the rival colonist is hidden outside my live vision")
	t.check(o.rects.has(_dot(v, a0)), "e: me=0: my colonist draws")
	_see(ex0, int(b1.x), int(b1.y), false)
	o = Recorder.new()
	MapView.draw_marks(o, v, s, 0)
	t.check(o.circles.has(_fire_at(v, b1)), "e: me=0: the rival campfire's light draws once its tile is explored")
	t.check(not o.rects.has(_dot(v, a1)), "e: me=0: explored but not live: the rival colonist stays hidden")
	_see(ex0, int(b1.x), int(b1.y), true)
	o = Recorder.new()
	MapView.draw_marks(o, v, s, 0)
	t.check(o.rects.has(_dot(v, a1)), "e: me=0: the rival colonist draws inside my live vision")
	# The rival sees mine the same way (me = 1): player 0's fire and colonist hidden, its own drawn.
	var v1 := FakeView.new()
	v1.me = 1
	var o1 := Recorder.new()
	MapView.draw_marks(o1, v1, s, 0)
	t.check(not o1.circles.has(_fire_at(v1, b0)), "e: me=1: player 0's campfire light is hidden by my fog")
	t.check(o1.circles.has(_fire_at(v1, b1)), "e: me=1: my own campfire light draws")
	t.check(not o1.rects.has(_dot(v1, a0)), "e: me=1: player 0's colonist is hidden by my fog")
	t.check(o1.rects.has(_dot(v1, a1)), "e: me=1: my own colonist draws")
	c0.agents.erase(a0)
	c1.agents.erase(a1)

# --- f. ambience: fires a rival has are heard only where I have explored --------------------------------------------

func test_mp_view_fog2_f_ambience_fires(t) -> void:
	var s = _duo(t)
	if s == null:
		return
	var c1 = s.players[1].colony
	var b0 = _camp(s, 0)
	var b1 = _camp(s, 1)
	t.check(b0 != null and b1 != null, "f: both players placed a campfire near home")
	if b0 == null or b1 == null:
		return
	b0["done"] = true
	b1["done"] = true
	var f0 := _centre(b0)
	var f1 := _centre(b1)
	var crate = null
	for b in c1.buildings:
		if b.kind != "campfire":
			crate = b
			break
	t.check(crate != null, "f: setup: player 1 has a building besides the campfire")
	if crate == null:
		return
	crate["fire"] = 5
	var burn := _centre(crate)
	var amb = Ambience.new()
	amb.me = 0
	amb._find_fires(s)
	t.check(not amb._fires.has(f1), "f: me=0: the rival campfire is not heard on land I have not explored")
	t.check(amb._fires.has(f0), "f: me=0: my campfire is heard")
	t.check(not amb._burning.has(burn), "f: me=0: the rival burning building is not heard on land I have not explored")
	var ex0 = s.players[0].explore
	_see(ex0, f1.x, f1.y, false)
	_see(ex0, burn.x, burn.y, false)
	amb._find_fires(s)
	t.check(amb._fires.has(f1), "f: me=0: the rival campfire is heard once its tile is explored")
	t.check(amb._burning.has(burn), "f: me=0: the rival burning building is heard once its tile is explored")
	amb.me = 1
	amb._find_fires(s)
	t.check(not amb._fires.has(f0), "f: me=1: player 0's campfire is not heard (unexplored by me)")
	t.check(amb._fires.has(f1), "f: me=1: my own campfire is heard")
	t.check(amb._burning.has(burn), "f: me=1: my own burning building is heard")
	crate["fire"] = 0
	amb.free()
	# N = 1: every fire is heard (no fog), whatever `me` says.
	var s1 = _solo()
	var bs = _camp(s1, 0)
	t.check(bs != null, "f: N=1: placed a campfire near home")
	if bs == null:
		return
	bs["done"] = true
	var a1 = Ambience.new()
	a1.me = 1
	a1._find_fires(s1)
	t.check(a1._fires.has(_centre(bs)), "f: N=1: my campfire is heard")
	a1.free()

# --- g. sfx events: a rival's building hammer only inside my live vision --------------------------------------------

func test_mp_view_fog2_g_rival_hammer_needs_live(t) -> void:
	var s = _duo(t)
	if s == null:
		return
	var b0 = _camp(s, 0)
	var b1 = _camp(s, 1)
	t.check(b0 != null and b1 != null, "g: both players placed a campfire site near home")
	if b0 == null or b1 == null:
		return
	t.check(not bool(b0.done) and not bool(b1.done), "g: setup: both campfires are unfinished sites")
	var ev = SfxEvents.new()
	ev.main = FakeMain.new()
	ev.me = 0
	var sfx := FakeSfx.new()
	ev._citizens(sfx, s)
	t.check(int(ev.heard) == 0, "g: the first pass only records progress (heard %d)" % int(ev.heard))
	b1["progress"] = int(b1.progress) + 10
	ev._citizens(sfx, s)
	t.check(int(ev.heard) == 0, "g: me=0: a rival site's hammer outside my vision is silent (heard %d)" % int(ev.heard))
	var ex0 = s.players[0].explore
	_see(ex0, int(b1.x), int(b1.y), false)
	b1["progress"] = int(b1.progress) + 10
	ev._citizens(sfx, s)
	t.check(int(ev.heard) == 0, "g: me=0: explored but not live: the rival hammer stays silent (heard %d)" % int(ev.heard))
	_see(ex0, int(b1.x), int(b1.y), true)
	b1["progress"] = int(b1.progress) + 10
	ev._citizens(sfx, s)
	t.check(int(ev.heard) == 1, "g: me=0: inside my live vision the rival hammer is heard (heard %d, want 1)" % int(ev.heard))
	b0["progress"] = int(b0.progress) + 10
	ev._citizens(sfx, s)
	t.check(int(ev.heard) == 2, "g: me=0: my own site's hammer is heard (heard %d, want 2)" % int(ev.heard))
	ev.me = 1
	b0["progress"] = int(b0.progress) + 10
	ev._citizens(sfx, s)
	t.check(int(ev.heard) == 2, "g: me=1: player 0's hammer outside my vision is silent (heard %d, want 2)" % int(ev.heard))
	b1["progress"] = int(b1.progress) + 10
	ev._citizens(sfx, s)
	t.check(int(ev.heard) == 3, "g: me=1: my own site's hammer is heard (heard %d, want 3)" % int(ev.heard))
	t.check(sfx.calls == int(ev.heard), "g: every heard sound went through play_at (%d calls)" % sfx.calls)
	ev.free()
	sfx.free()
