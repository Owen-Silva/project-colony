extends RefCounted
## Lane breakfx: game/break_fx.gd (pooled break / fall / collapse FX), game/art/break_art.gd and the
## object_layer lift API. Everything runs outside the scene tree (nodes freed at the end of each test).

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const Commands = preload("res://sim/commands.gd")
const Hauling = preload("res://sim/hauling.gd")
const Art = preload("res://game/art/art.gd")
const ObjectLayer = preload("res://game/object_layer.gd")
const BreakFX = preload("res://game/break_fx.gd")
const ChunkRenderer = preload("res://game/chunk_renderer.gd")
const T = Defs.Terrain
const DT := 1.0 / 30.0

class FakeView:
	var sim
	var origin := Vector2.ZERO
	var cam_ux := 0.0

## Sim + object layer (the hero's chunk built) + fx, outside the tree.
func _rig(seed: int) -> Dictionary:
	var s = Sim.new()
	s.new_game(seed)
	var ys := Node2D.new()
	var ol = ObjectLayer.new()
	ol.ysort = ys
	ol.setup(s.world)
	var ht: Vector2i = s.hero_tile()
	for dy in [-1, 0, 1]:
		for dx in [-1, 0, 1]:
			ol.build(Vector2i(floori(ht.x / 32.0) + dx, floori(ht.y / 32.0) + dy))
	ol.flush()
	var cv := FakeView.new()
	cv.sim = s
	cv.cam_ux = float(s.hero_x) / (Defs.SUB / Defs.TILE_PX)
	var fx = BreakFX.new()
	fx.setup(cv, ol, ys)
	fx.advance(s, DT)
	return {"sim": s, "ys": ys, "ol": ol, "fx": fx}

func _free(r: Dictionary) -> void:
	r.fx.free()
	r.ol.free()
	r.ys.free()

## A tile of terrain `t` in the hero's reach (or [] if none).
func _near(s, t: int, reach: int = Defs.HERO_REACH) -> Array:
	var h: Vector2i = s.hero_tile()
	for r in range(1, reach + 1):
		for dy in range(-r, r + 1):
			for dx in range(-r, r + 1):
				if maxi(absi(dx), absi(dy)) != r:
					continue
				var p := h + Vector2i(dx, dy)
				if s.world.tile(p.x, p.y) == t and not s.world.blocked.has(Defs.tkey(p.x, p.y)):
					return [p]
	return []

func _rig_with(t: int) -> Dictionary:
	for seed in [11, 7, 23, 42, 77, 101, 5, 3]:
		var r := _rig(seed)
		var p := _near(r.sim, t)
		if not p.is_empty():
			r["tile"] = p[0]
			return r
		_free(r)
	return {}

func _run(fx, s, secs: float) -> void:
	for i in int(secs / DT):
		fx.advance(s, DT)

func test_break_art_sprites(t) -> void:
	var a = Art.get_set()
	var names := ["break/log", "break/logs", "break/rubble/wood", "break/rubble/stone", "break/chunk_coal/0", "break/chunk_iron/0"]
	for i in 6:
		names.append("break/dust/%d" % i)
	for i in 4:
		names.append_array(["break/leaf/%d" % i, "break/needle/%d" % i, "break/chunk/%d" % i])
	for k in range(1, 4):
		names.append("break/crack/%d" % k)
		for n in 6:
			names.append("break/notch/%d/%d" % [n, k])
		for n in 3:
			names.append("break/boulder/%d/%d" % [n, k])
			t.check(a.size("break/boulder/%d/%d" % [n, k]) == a.size("boulder/%d" % n) \
				and a.origin("break/boulder/%d/%d" % [n, k]) == a.origin("boulder/%d" % n), "cracked boulder %d/%d lines up" % [n, k])
	for nm in names:
		t.check(a.regions.has(nm), "missing sprite " + nm)
	# build cost alone (a.ms["break_art"] also counts compiling the script on first load)
	var s2 = load("res://game/art/art_set.gd").new()
	for nm in a.images:
		if String(nm).begins_with("tree/") or String(nm).begins_with("boulder/"):
			s2.images[nm] = a.images[nm]
			s2.origins[nm] = a.origins[nm]
	var t0 := Time.get_ticks_usec()
	load("res://game/art/break_art.gd").build(s2, Art.ART_SEED)
	var ms := (Time.get_ticks_usec() - t0) / 1000.0
	print("  break_art: build %.1f ms, with first load %.1f ms" % [ms, float(a.ms.get("break_art", 0.0))])
	t.check(ms < 40.0, "break_art build %.1f ms (budget 40)" % ms)

func test_lift_matches_static_layer(t) -> void:
	var r := _rig_with(T.FOREST)
	if r.is_empty():
		t.check(false, "no forest near the hero in any seed")
		return
	var ol = r.ol
	var p: Vector2i = r.tile
	var sp: Array = ol.object_sprite(p.x, p.y, T.FOREST)
	t.check(sp.size() == 3, "object_sprite gives [name, foot, flip]")
	var before: int = ol.objects_drawn
	var found := _row_has(ol, p, sp)
	t.check(found, "the static row draws the tree exactly where object_sprite says")
	ol.set_hidden(p.x, p.y, true)
	t.check(ol.objects_drawn == before - 1 and not _row_has(ol, p, sp), "hidden: one object fewer, that tree gone")
	t.check(ol.is_hidden(p.x + Defs.WORLD_W, p.y), "hidden key wraps across the seam")
	ol.build(Vector2i(floori(p.x / 32.0), floori(p.y / 32.0)))
	ol.flush()
	t.check(not _row_has(ol, p, sp), "a chunk rebuild keeps it hidden")
	ol.set_hidden(p.x, p.y, false)
	t.check(ol.objects_drawn == before and _row_has(ol, p, sp), "shown again: count and draw restored")
	_free(r)

func _row_has(ol, p: Vector2i, sp: Array) -> bool:
	var k := Vector2i(floori(p.x / 32.0), floori(p.y / 32.0))
	var e: Dictionary = ol._live.get(k, {})
	if e.is_empty():
		return false
	var ly := p.y - k.y * 32
	var row_y := float(ly * Defs.TILE_PX + ObjectLayer.ROW_FOOT)
	var a = Art.get_set()
	var src := Rect2(a.regions[sp[0]])
	var o := Vector2(a.origins[sp[0]])
	var foot: Vector2 = Vector2((p.x - k.x * 32) * Defs.TILE_PX, ly * Defs.TILE_PX) + sp[1] - Vector2(0, row_y)
	var want := ObjectLayer.dst_rect(foot, o, src.size, sp[2])
	for c in e.rows.get_children():
		if c.position.y != row_y:
			continue
		for it in c.items:
			if it[0] == src and it[1] == want:
				return true
	return false

## The hero chops a tree through real sim commands: lifted while worked (notch + chips), then it falls away
## from the hero, leaves a stump and a log pile, and everything is handed back. The sim never notices.
func test_hero_chop_fells_tree_view_only(t) -> void:
	var r := _rig_with(T.FOREST)
	if r.is_empty():
		t.check(false, "no forest near the hero in any seed")
		return
	var s = r.sim
	var fx = r.fx
	var p: Vector2i = r.tile
	var twin = Sim.new()
	twin.new_game(s.seed)
	s.enqueue(Commands.gather(s.tick, p.x, p.y))
	twin.enqueue(Commands.gather(twin.tick, p.x, p.y))
	var lifted := false
	var fell_tick := -1
	var max_stage := 0
	for i in 400:
		s.step()
		twin.step()
		fx.advance(s, DT)
		if fx.works_live() > 0:
			lifted = lifted or r.ol.is_hidden(p.x, p.y)
			for key in fx._works:
				max_stage = maxi(max_stage, fx._works[key].stage)
		if s.world.tile(p.x, p.y) != T.FOREST:
			fell_tick = s.tick
			break
	t.check(lifted, "the worked tree is lifted out of the static layer")
	t.check(max_stage >= 2, "break stages advance with the work (max stage %d)" % max_stage)
	t.check(fell_tick > 0, "the hero felled the tree")
	t.check(fx.fx_live() == 1 and fx.handle_at(p) != 0, "a fall is playing on that tile")
	t.check(not r.ol.is_hidden(p.x, p.y), "the stump is back in the static layer")
	var f = fx._fx[0]
	var hero_dx := BreakFX._wrap_dx(f.wx - float(s.hero_x) / (Defs.SUB / Defs.TILE_PX))
	_run(fx, s, 1.0)
	if f.mode == 0:
		t.check(signf(f.main.rotation) == signf(hero_dx) and absf(absf(f.main.rotation) - PI * 0.5) < 0.2,
			"falls flat AWAY from the hero (rot %.2f, hero dx %.1f)" % [f.main.rotation, hero_dx])
	else:
		t.check((f.mode == 1) == (f.wy < float(s.hero_y) / (Defs.SUB / Defs.TILE_PX)), "falls north/south AWAY from the hero (mode %d)" % f.mode)
	t.check(fx.particles_live() > 0, "dust and leaves on impact")
	_run(fx, s, 3.0)
	t.check(fx._fx.is_empty() or fx._fx[0].aux != null, "the trunk turned into a log pile")
	_run(fx, s, 4.0)
	t.check(fx.fx_live() == 0 and fx.pieces_used() == 0 and fx.particles_live() == 0, "all handed back (fx %d, pieces %d, particles %d)" % [fx.fx_live(), fx.pieces_used(), fx.particles_live()])
	fx.advance(s, DT)
	t.check(fx.process_usec == 0, "nothing runs when nothing is live")
	t.check(s.state_hash() == twin.state_hash(), "the sim is untouched by the view (state hash equal)")
	_free(r)

## The trunk pile the sim drops on the felling tick stays hidden (owns_tree, ground_items' hide_trunk hook) from that
## tick on, even before break_fx has run that frame (ground_items builds first), through the whole fall; it shows once
## the fall has landed and main released it. The fall lies the way the pile's DIR says (its landing pose = the pile's).
func test_trunk_pile_hidden_until_landing(t) -> void:
	var r := _rig_with(T.FOREST)
	if r.is_empty():
		t.check(false, "no forest near the hero in any seed")
		return
	var s = r.sim
	var fx = r.fx
	var p: Vector2i = r.tile
	var landed: Array = []
	fx.felled.connect(func(tt: Vector2i, hh: int) -> void: landed.append([tt, hh]))
	s.enqueue(Commands.gather(s.tick, p.x, p.y))
	var felled := false
	var owned_first := false
	for i in 400:
		s.step()
		if s.world.tile(p.x, p.y) != T.FOREST:
			felled = true
			owned_first = fx.handle_at(p) == 0 and fx.owns_tree(p)
			break
		fx.advance(s, DT)
	t.check(felled, "the hero felled the tree")
	t.check(owned_first, "felling tick, before break_fx runs: no fall yet but the tree's work owns the tile")
	var pl = s.colony.ground.pile_at(p.x, p.y)
	t.check(pl != null and int(pl[Hauling.K]) == Hauling.TRUNK, "the sim dropped the trunk on the stump (%s)" % [pl])
	fx.advance(s, DT)
	var h: int = fx.handle_at(p)
	t.check(h != 0 and fx.owns_tree(p), "the fall owns the tile")
	var f = fx._handles.get(h)
	if pl != null and f != null:
		var d := int(pl[Hauling.DIR])
		var want := 2 if d == 2 else (1 if d == 6 else 0)
		var sgn_ok: bool = want != 0 or f.sgn == (-1.0 if d >= 3 and d <= 5 else 1.0)
		t.check(f.mode == want and f.dir == d and sgn_ok, "falls the way the pile lies (dir %d: mode %d, sgn %.0f)" % [d, f.mode, f.sgn])
	# the ground shadow: object_layer's (the standing tree's, under it while chopped) carries on, full, where it was
	fx._view = Rect2(-1.0e7, -1.0e7, 2.0e7, 2.0e7)    # advance() outside _process never sets the view: see it all
	var sp: Array = r.ol.object_sprite(p.x, p.y, T.FOREST)
	var sd: Array = fx.shade_draws()
	if f != null and not sp.is_empty():
		var sname: String = sp[0] + ".shadow" if fx.art.regions.has(sp[0] + ".shadow") else "shadow/xl"
		var foot := Vector2(p.x * Defs.TILE_PX + sp[1].x, p.y * Defs.TILE_PX + sp[1].y)
		var o := Vector2(fx.art.origins.get(sname, Vector2i.ZERO))
		var at_foot: bool = not sd.is_empty() and sd[0][1].position.is_equal_approx(Vector2(fx._near_x(foot.x), foot.y) - o)
		t.check(f.shadow == sname and sd.size() == 1 and sd[0][0] == sname and sd[0][3] == 1.0 and at_foot,
				"the fall starts on the standing tree's own ground shadow, full, at its foot, no lying one yet (%s: %s)" % [sname, sd])
	var frames := 0
	var lost := 0
	while landed.is_empty() and frames < 90:
		if not fx.owns_tree(p):
			lost += 1
		fx.advance(s, DT)
		frames += 1
	t.check(not landed.is_empty() and landed[0][1] == h, "the fall landed after %d frames (felled signal)" % frames)
	t.check(frames >= 20 and lost == 0, "owned through the whole fall (%d frames, %d not owned)" % [frames, lost])
	if f != null:
		var rot: float = f.main.rotation if f.main != null else 0.0
		var sy: float = f.main.scale.y if f.main != null else 0.0
		var flat := absf(rot - f.sgn * PI * 0.5) < 0.001 if f.mode == 0 else (absf(rot) < 0.001 and is_equal_approx(sy, 0.5 if f.mode == 1 else -0.5))
		t.check(flat, "landed in its exact lying pose (mode %d, rot %.4f, scale y %.2f)" % [f.mode, rot, sy])
	t.check(fx.owns_tree(p), "still owned at the landing until main releases it")
	if f != null:
		var sl: Array = fx.shade_draws()
		var lie := "haul/trunk_shadow/%d" % BreakFX.LIE_SHADOW[f.dir]
		t.check(sl.size() == 1 and sl[0][0] == lie and sl[0][3] == 1.0, "landed: only the lying trunk's shadow, full (%s)" % [sl])
	fx.release(h)
	t.check(not fx.owns_tree(p), "released: the pile shows")
	_run(fx, s, 1.0)
	t.check(fx.fx_live() == 0 and fx.pieces_used() == 0, "all handed back (fx %d, pieces %d)" % [fx.fx_live(), fx.pieces_used()])
	_free(r)

## A stump stands on its tree's forest floor: the terrain shader's id map draws STUMP as FOREST, so the ground does not
## flip to grass under a tree that has only begun to fall (it changes when the stump is dug out).
func test_stump_keeps_forest_floor(t) -> void:
	var ids := PackedByteArray([T.GRASS, T.STUMP, T.FOREST, T.WATER, T.STUMP, T.STUMP, T.BUSH])
	ChunkRenderer._stump_floor(ids)
	t.check(ids == PackedByteArray([T.GRASS, T.FOREST, T.FOREST, T.WATER, T.FOREST, T.FOREST, T.BUSH]),
			"every stump drawn on the forest floor, nothing else touched (%s)" % [ids])
	var none := PackedByteArray([T.GRASS, T.SAND])
	ChunkRenderer._stump_floor(none)
	t.check(none == PackedByteArray([T.GRASS, T.SAND]), "a map with no stump is unchanged")

func test_pool_caps(t) -> void:
	var r := _rig(11)
	var fx = r.fx
	var s = r.sim
	for i in 60:
		fx._burst(BreakFX.P_CHIP, fx.S_CHIP_STONE, 3, 0.0, 0.0, 4.0, 40, 50.0, 80.0, 0.0, 1.0)
	t.check(fx.particles_live() == BreakFX.PART_CAP and fx.peak_particles <= BreakFX.PART_CAP, "particles capped at %d (live %d)" % [BreakFX.PART_CAP, fx.particles_live()])
	var h: Vector2i = s.hero_tile()
	var handles := 0
	for i in BreakFX.PIECE_CAP + 40:
		if fx.fell(h + Vector2i(i % 20 - 10, i / 20 - 4), Vector2.RIGHT) != 0:
			handles += 1
	t.check(handles == BreakFX.PIECE_CAP and fx.pieces_used() == BreakFX.PIECE_CAP, "pieces capped at %d (%d falls)" % [BreakFX.PIECE_CAP, handles])
	t.check(fx.dropped > 0 and fx.peak_pieces <= BreakFX.PIECE_CAP, "over the caps FX are dropped, never grown")
	fx.collapse({"kind": "storage", "x": h.x, "y": h.y, "w": 2, "h": 2, "done": true})
	t.check(fx.pieces_used() <= BreakFX.PIECE_CAP, "a collapse at the cap stays within it")
	_run(fx, s, 6.0)
	t.check(fx.pieces_used() == 0 and fx.particles_live() == 0 and fx.fx_live() == 0, "everything returns to the pools")
	t.check(r.ol.hidden_count() == 0, "no tile left hidden")
	_free(r)

## Hauling lane: keep a trunk lying, turn it into logs on demand, release it.
func test_keep_logs_release(t) -> void:
	var r := _rig(11)
	var fx = r.fx
	var s = r.sim
	var tile: Vector2i = s.hero_tile() + Vector2i(3, 0)
	var h: int = fx.fell(tile, Vector2.LEFT)
	t.check(h != 0 and fx.handle_at(tile) == h, "fell() gives a handle, found by tile")
	fx.keep(h)
	_run(fx, s, 8.0)
	var f = fx._handles.get(h)
	t.check(fx.is_live(h) and f != null and f.main != null and absf(f.main.rotation + PI * 0.5) < 0.01, "kept: still lying flat (to the left)")
	fx.to_logs(h)
	_run(fx, s, 1.0)
	t.check(f.aux != null and f.main == null and f.aux.modulate.a == 1.0, "to_logs: the trunk became a log pile")
	_run(fx, s, 5.0)
	t.check(fx.is_live(h) and f.aux != null, "the kept pile stays until released")
	fx.release(h)
	_run(fx, s, 0.5)
	t.check(not fx.is_live(h) and fx.pieces_used() == 0, "released: gone, pieces back")
	fx.keep_felled = true
	var h2: int = fx.fell(tile, Vector2.UP)
	_run(fx, s, 6.0)
	t.check(fx.is_live(h2), "keep_felled keeps every felled trunk")
	_free(r)

## A building deconstructed through the sim collapses; a creature killed falls over; both clean up.
func test_collapse_and_knock_down(t) -> void:
	var r := _rig(11)
	var fx = r.fx
	var s = r.sim
	var h: Vector2i = s.hero_tile()
	var id := -1
	for dy in range(2, 9):
		for dx in range(-8, 9):
			if id < 0 and s.placement_error("storage", h.x + dx, h.y + dy) == "":
				id = s.colony.place("storage", h.x + dx, h.y + dy)
	t.check(id > 0, "placed a storage")
	if id > 0:
		s.colony.complete(s.colony.building(id))
		s.step()
		fx.advance(s, DT)
		s.enqueue(Commands.deconstruct(s.tick, id))
		s.step()
		fx.advance(s, DT)
		t.check(s.colony.building(id) == null, "deconstructed")
		var col := false
		for f in fx._fx:
			col = col or f.kind == BreakFX.FX_COLLAPSE
		t.check(col and fx.pieces_used() >= 4, "it collapses in pieces (%d)" % fx.pieces_used())
		_run(fx, s, 4.0)
		t.check(fx.fx_live() == 0 and fx.pieces_used() == 0, "collapse cleaned up")
	var cr: Dictionary = s.creatures.spawn(Defs.Creature.GRAZER, h + Vector2i(2, 2))
	s.step()
	fx.advance(s, DT)
	cr.hp = 0
	s.creatures.list.erase(cr)
	s.step()
	fx.advance(s, DT)
	var down := false
	for f in fx._fx:
		down = down or f.kind == BreakFX.FX_DOWN
	t.check(down, "a killed grazer falls over")
	_run(fx, s, 2.5)
	t.check(fx.fx_live() == 0 and fx.pieces_used() == 0, "the body faded and was freed")
	_free(r)

## CPU cost of 20 trees being chopped + 20 falling + a collapse (headless; GDScript time only).
func test_cpu_cost_report(t) -> void:
	var r := _rig(11)
	var fx = r.fx
	var s = r.sim
	var h: Vector2i = s.hero_tile()
	var tiles: Array = []
	for dy in range(-12, 13):
		for dx in range(-16, 17):
			var p := h + Vector2i(dx, dy)
			if tiles.size() < 20 and s.world.tile(p.x, p.y) == T.FOREST:
				tiles.append(p)
	var us := 0
	var n := 0
	for i in 60:
		for p in tiles:
			fx.debug_work(Defs.tkey(p.x, p.y), i / 60.0, Vector2(p.x * 32 - 20, p.y * 32 + 20))
		fx.advance(s, DT)
		us += fx.process_usec
		n += 1
	var work_us := us / maxi(1, n)
	for p in tiles:
		fx.fell(p, Vector2.RIGHT)
	fx.collapse({"kind": "storage", "x": h.x, "y": h.y + 3, "w": 2, "h": 2, "done": true})
	us = 0
	n = 0
	for i in 90:
		fx.advance(s, DT)
		us += fx.process_usec
		n += 1
	print("  breakfx cpu: %d trees worked %d us/frame; %d falls + collapse %d us/frame (peak particles %d, pieces %d)" % [
		tiles.size(), work_us, tiles.size(), us / maxi(1, n), fx.peak_particles, fx.peak_pieces])
	t.check(fx.peak_particles <= BreakFX.PART_CAP and fx.peak_pieces <= BreakFX.PIECE_CAP, "stayed within the caps")
	_free(r)
