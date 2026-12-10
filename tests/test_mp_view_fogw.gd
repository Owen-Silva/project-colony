extends RefCounted
## Lane mp-view-fogw: PvP fog in the world view. Another player's buildings (and what stays on their tiles: roads,
## fires, standards) draw only on tiles I explored; their hero and colonists only in my live vision. My colony is
## unchanged, and a one-player world (N=1) behaves exactly as before (no hidden things, no fog state).
## Tests poke explore data directly (masks = explored, counts = live) instead of walking a hero over.

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const Explore = preload("res://sim/explore.gd")
const MeView = preload("res://game/me_view.gd")
const ColonyView = preload("res://game/colony_view.gd")
const ChunkRenderer = preload("res://game/chunk_renderer.gd")
const NightOverlay = preload("res://game/night_overlay.gd")
const GroundItems = preload("res://game/ground_items_layer.gd")

const SEED := 31337

class FakeMain extends RefCounted:
	var zoom := 1.0
	func tile_to_screen(_t: Vector2i) -> Vector2:
		return Vector2(50, 50)
	func screen_center() -> Vector2:
		return Vector2(50, 50)

class SimMain extends RefCounted:
	var sim

## Two players: pid 1 lands ~400 tiles east of pid 0 (out of pid 0's explore and vision).
static func _duo(t):
	var s = Sim.new()
	s.new_game(SEED)
	var h: Vector2i = s.players[0].colony.home
	var p = s.add_player("Bea", "", 1, s.find_landing(posmod(h.x + 400, Defs.WORLD_W), h.y))
	t.check(p != null and s.players.size() == 2, "setup: a second player landed")
	return s if p != null else null

## Marks the tiles within r of (tx, ty) explored in `ex` (and live too when `live`).
static func reveal(ex, tx: int, ty: int, r: int, live: bool) -> void:
	for y in range(maxi(ty - r, 0), mini(ty + r, Defs.WORLD_H - 1) + 1, Explore.CELL):
		for x in range(tx - r, tx + r + 1, Explore.CELL):
			var cx := posmod(x, Defs.WORLD_W) / Explore.CELL
			var cy := y / Explore.CELL
			ex.masks[Explore.chunk_of_cell(cx, cy)] = true
			if live:
				ex.counts[Explore.cell_key(cx, cy)] = 1
	ex.version += 1

func _view(s):
	var cv = ColonyView.new()
	cv.sim = s
	cv.ysort = Node2D.new()
	cv.shadows = Node2D.new()
	cv.ysort.add_child(cv.hero_node)
	cv.shadows.add_child(cv._hero_shadow)
	return cv

func _done(cv) -> void:
	cv.ysort.free()
	cv.shadows.free()
	cv.free()

func _rival_drawn(cv, c) -> int:
	var n := 0
	for b in c.buildings:
		if cv._bld.has(b.id):
			n += 1
	return n

func test_mpfogw_rival_buildings_need_explored(t) -> void:
	var s = _duo(t)
	if s == null:
		return
	var c1 = s.players[1].colony
	t.check(c1.buildings.size() > 0, "setup: the rival has a hall")
	var ex = s.players[0].explore
	var hall = c1.buildings[0]
	t.check(not ex.is_explored(hall.x, hall.y), "setup: the rival hall is outside my explore")
	var cv = _view(s)
	cv.update_sprites(0.016)
	var mine_all := true
	for b in s.players[0].colony.buildings:
		mine_all = mine_all and cv._bld.has(b.id)
	t.check(mine_all, "my buildings are drawn")
	t.check(_rival_drawn(cv, c1) == 0, "no rival building is drawn outside my explore (%d)" % _rival_drawn(cv, c1))
	t.check(not cv._flags.has(1) or not cv._flags[1].visible, "the rival standard is hidden in fog")
	reveal(ex, c1.home.x, c1.home.y, 48, false)   # explored, not live
	cv.update_sprites(0.016)
	t.check(cv._bld.has(hall.id), "the rival hall is drawn once its tile is explored")
	t.check(_rival_drawn(cv, c1) == c1.buildings.size(), "every explored rival building is drawn")
	t.check(cv._flags.has(1) and cv._flags[1].visible, "the rival standard shows on explored land")
	_done(cv)

func test_mpfogw_rival_hero_needs_live_vision(t) -> void:
	var s = _duo(t)
	if s == null:
		return
	var ex = s.players[0].explore
	var c1 = s.players[1].colony
	var cv = _view(s)
	cv.update_sprites(0.016)
	var shown := false
	for o in cv._others:
		shown = shown or (o.on and o.n.visible)
	t.check(not shown and cv._name_n == 1, "a rival hero outside my vision: no rig, only my plate (%d)" % cv._name_n)
	reveal(ex, c1.home.x, c1.home.y, 48, false)
	cv.update_sprites(0.016)
	shown = false
	for o in cv._others:
		shown = shown or (o.on and o.n.visible)
	t.check(not shown and cv._name_n == 1, "explored but not live: the rival hero stays hidden")
	reveal(ex, c1.home.x, c1.home.y, 48, true)
	cv.update_sprites(0.016)
	t.check(cv._others.size() == 1 and cv._others[0].on and cv._others[0].n.visible, "in my live vision the rival hero is drawn")
	t.check(cv._name_n == 2 and cv._name_txt[1] == "Bea", "and gets a name plate")
	_done(cv)

func test_mpfogw_rival_roads_need_explored(t) -> void:
	var s = _duo(t)
	if s == null:
		return
	var c0 = s.players[0].colony
	var c1 = s.players[1].colony
	var mine_tk := Defs.tkey(c0.home.x + 3, c0.home.y + 3)
	var riv_tk := Defs.tkey(c1.home.x + 3, c1.home.y + 3)
	c0.roads[mine_tk] = 1
	c1.roads[riv_tk] = 1
	var cr = ChunkRenderer.new()
	cr.world = s.world
	cr._sim = s
	cr._pn = 2
	cr.colony = c0
	cr.me = 0
	cr._colony_world = s.world
	var roads: Dictionary = cr._roads()
	t.check(roads.has(mine_tk), "my road is merged")
	t.check(not roads.has(riv_tk), "a rival road outside my explore is not merged")
	t.check(not cr._road_fogk.is_empty(), "the fogged rival road waits for my explore")
	reveal(s.players[0].explore, c1.home.x, c1.home.y, 48, false)
	for i in ChunkRenderer.ROAD_FOG_FRAMES + 2:
		cr._road_fog_step()
	t.check(cr._roads().has(riv_tk), "the rival road is merged once explored")
	t.check(cr._road_fogk.is_empty(), "no fogged rival road left")
	cr._mp_roads_n = -1                          # a full refill keeps it (sticky)
	t.check(cr._roads().has(riv_tk) and cr._roads().has(mine_tk), "a refill keeps explored rival roads")
	cr.free()

func test_mpfogw_rival_fire_needs_explored(t) -> void:
	var s = _duo(t)
	if s == null:
		return
	var n = NightOverlay.new()
	var m := FakeMain.new()
	n.darkness = 1.0
	n.me = 0
	var c1 = s.players[1].colony
	var before: int = n._collect(s, m, Vector2(100, 100)).size()
	c1.buildings[0]["fire"] = 5
	t.check(n._collect(s, m, Vector2(100, 100)).size() == before, "a rival fire in fog lights nothing")
	var b = c1.buildings[0]
	reveal(s.players[0].explore, b.x, b.y, 16, false)
	t.check(n._collect(s, m, Vector2(100, 100)).size() == before + 1, "an explored rival fire lights the night")
	c1.buildings[0]["fire"] = 0
	n.free()

## A helper ground layer (a rival's piles) re-checks the chunks that hid a pile only when my explore grows, and
## every live chunk when my explore object changes.
func test_mpfogw_rival_piles_recheck_on_explore(t) -> void:
	var s = _duo(t)
	if s == null:
		return
	var L = GroundItems.new()
	var fm := SimMain.new()
	fm.sim = s
	L.main = fm
	L.pid = 1
	L.me = 0
	var a := Vector2i(0, 0)
	var b := Vector2i(1, 0)
	L._live = {a: {"sig": 5, "fog": true}, b: {"sig": 7}}
	L._fog_step()
	t.check(int(L._live[a].sig) == -1 and int(L._live[b].sig) == -1, "a new explore must re-check every live chunk")
	L._live[a].sig = 5
	L._live[b].sig = 7
	for i in GroundItems.FOG_FRAMES + 2:
		L._fog_step()
	t.check(int(L._live[a].sig) == 5, "no explore growth: no re-check")
	var ex = MeView.explore(s, 0)
	ex.version += 1
	for i in GroundItems.FOG_FRAMES + 2:
		L._fog_step()
	t.check(int(L._live[a].sig) == -1, "explore grew: the chunk that hid a pile re-checks")
	t.check(int(L._live[b].sig) == 7, "explore grew: a chunk that hid nothing is left alone")
	L._live = {}
	L.free()

func test_mpfogw_one_player_unchanged(t) -> void:
	var s = Sim.new()
	s.new_game(SEED)
	t.check(not MeView.is_mp(s), "one player is not MP")
	var cv = _view(s)
	var kids: int = cv.ysort.get_child_count()
	cv.update_sprites(0.016)
	cv.update_sprites(0.016)
	var all := true
	for b in s.colony.buildings:
		all = all and cv._bld.has(b.id)
	t.check(all, "N=1: every building drawn")
	t.check(cv._fog_b.is_empty() and cv.fog_gen == 0 and cv._fog_me == -1, "N=1: no fog state")
	t.check(cv._others.is_empty() and cv._flags.is_empty() and cv._names == null, "N=1: no MP nodes")
	t.check(cv.ysort.get_child_count() >= kids, "N=1: hero and colony nodes as before")
	_done(cv)
	var cr = ChunkRenderer.new()
	cr.world = s.world
	cr._sim = s
	cr._pn = 1
	cr.colony = s.colony
	var tk := Defs.tkey(s.colony.home.x + 2, s.colony.home.y + 2)
	s.colony.roads[tk] = 1
	t.check(cr._roads() == s.colony.roads and is_same(cr._roads(), s.colony.roads), "N=1: the roads are my colony's dict itself")
	cr._road_fog_step()
	t.check(cr._road_fogk.is_empty() and cr._road_seen.is_empty() and cr._road_ex == null, "N=1: no road fog state")
	cr.free()
	var n = NightOverlay.new()
	n.darkness = 1.0
	var m := FakeMain.new()
	var before: int = n._collect(s, m, Vector2(100, 100)).size()
	s.colony.buildings[0]["fire"] = 5
	t.check(n._collect(s, m, Vector2(100, 100)).size() == before + 1, "N=1: my fire lights the night as before")
	s.colony.buildings[0]["fire"] = 0
	n.free()
