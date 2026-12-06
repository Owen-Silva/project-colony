extends RefCounted
## Lane trade (view): game/caravan_layer.gd draws other civilizations' caravans walking to your storage, plus
## main.gd's hookup of the layer and of ui/trade_screen.gd (the screen's own tests: tests/test_trade_screen.gd).
## Scene tests (tree up): a layer is built by hand (sim + a y-sort parent) and driven like main drives it.

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const Trade = preload("res://sim/trade.gd")
const CaravanLayer = preload("res://game/caravan_layer.gd")
const R = Defs.Res

const SEED := 4242
const VP := Vector2(960, 540)            # view in world px (1920x1080 at 2x)

## Fog stub: no cell is live (the map-fog rule hides foreign walkers).
class NoVision extends RefCounted:
	func is_live(_tx: int, _ty: int) -> bool:
		return false

## A game with one met civ's caravan dispatched (the short road: far_ticks 1). Returns [sim, caravan] or [].
static func _caravan_game(t) -> Array:
	var s = Sim.new()
	s.new_game(SEED)
	s.explore.step(s)                    # live vision round the colony
	var cid := -1
	var bd := 1 << 30
	for c in s.civs.civ_ids():
		var d: int = s.trade.dist_of(c)
		if d >= 0 and d < bd and s.civs.life.civ[c].alive:
			bd = d
			cid = c
	t.check(cid >= 0, "a civ in reach")
	if cid < 0:
		return []
	var c = s.civs.life.civ[cid]         # the civ sells food, you sell logs (tests/test_trade.gd _prime)
	c.food = maxi(int(c.need), 1000) * 20
	c.goods = 0
	c.wealth = 1000000
	s.colony.stock[R.LOGS] = 150
	s.colony.stock[R.FOOD] = 20
	s.colony.stock[R.STONE] = 10
	s.trade.far_ticks = 1
	s.trade.meet(s, cid, "explored")
	var p: Dictionary = s.trade.plan(s, cid, s.tick)
	s.trade._dispatch(s, cid, p, s.tick)
	t.check(s.trade.caravans.size() == 1, "one caravan on the road")
	if s.trade.caravans.is_empty():
		return []
	return [s, s.trade.caravans[0]]

## Step the trade system alone to tick `until` (legs advance at trade.next_due).
static func _to(s, until: int) -> void:
	var guard := 0
	while guard < 100000 and s.trade.next_due <= until:
		guard += 1
		s.tick = maxi(s.tick, s.trade.next_due)
		s.trade.step(s)
	s.tick = maxi(s.tick, until)

## [layer, ysort, holder] under t.root; the caller frees the holder.
func _make(t, s) -> Array:
	var holder := Node2D.new()
	t.root.add_child(holder)
	var layer = CaravanLayer.new()
	holder.add_child(layer)
	var ys := Node2D.new()
	ys.y_sort_enabled = true
	holder.add_child(ys)
	layer.sim = s
	layer.ysort = ys
	return [layer, ys, holder]

## Camera (unwrapped world px) on a tile position; floating origin snapped like main does.
func _go(layer, tile: Vector2) -> Vector2:
	var cam := tile * float(Defs.TILE_PX)
	var cpx := float(Defs.CHUNK_SIZE * Defs.TILE_PX)
	layer.origin_x = snappedf(cam.x, cpx)
	layer.origin_y = snappedf(cam.y, cpx)
	layer.update_view(cam.x, cam.y, VP, 1.0)
	return cam

func _shown(ys: Node2D) -> Array:
	var out: Array = []
	for c in ys.get_children():
		if c.visible:
			out.append(c)
	return out

func scene_test_trade_view_caravan_on_screen_and_not_off(t) -> void:
	var g := _caravan_game(t)
	if g.is_empty():
		return
	var s = g[0]
	var cv: Dictionary = g[1]
	_to(s, int(cv.t1))                   # the far road is done: walking the real path to your storage
	t.check(String(cv.leg) == "in", "caravan on its approach path (leg %s)" % cv.leg)
	s.tick = (int(cv.t0) + int(cv.t1)) / 2
	var crew: Array = cv.crew
	var n := int(crew[0]) + int(crew[1]) + int(crew[2])
	var m := _make(t, s)
	var layer = m[0]
	var ys: Node2D = m[1]
	var head: Vector2 = s.trade.pos_of(cv, float(s.tick))[0]
	var cam := _go(layer, head)
	var shown := _shown(ys)
	t.check(layer.caravans_drawn == 1, "the caravan is drawn (%d)" % layer.caravans_drawn)
	t.check(layer.walkers_shown == n and shown.size() == n, "every walker on screen: %d shown, %d nodes, crew %d" % [layer.walkers_shown, shown.size(), n])
	var want := Vector2(head.x * Defs.TILE_PX - layer.origin_x, head.y * Defs.TILE_PX - layer.origin_y).round()
	var hit := false
	for c in shown:
		if (c as Node2D).position.distance_to(want) < 1.0:
			hit = true
	t.check(hit, "a walker stands at the sim's head position %s" % want)
	var flags := 0
	for key in layer._live:
		var w = layer._live[key]
		if w.flag != null and w.flag.visible and w.flag.texture != null:
			flags += 1
	t.check(flags == 1, "one pennant, on the head trader: %d" % flags)
	var shadows := 0
	for c in layer.get_children():
		if c is Sprite2D and c.visible:
			shadows += 1
	t.check(shadows >= n, "shadows under the walkers in the layer itself: %d" % shadows)
	# fog: the same caravan on cells you cannot see is not drawn
	var ex = s.explore
	s.explore = NoVision.new()
	layer.update_view(cam.x, cam.y, VP, 1.0)
	t.check(layer.walkers_shown == 0 and _shown(ys).is_empty(), "nothing shown off live vision")
	s.explore = ex
	# off screen: 200 tiles east, then on the far side of the seam's copy
	_go(layer, head + Vector2(200, 0))
	t.check(layer.walkers_shown == 0 and _shown(ys).is_empty(), "nothing shown off screen")
	var keep: Array = s.trade.caravans
	s.trade.caravans = []
	var none := _cost(layer, Vector2(cam.x, cam.y))
	s.trade.caravans = keep
	print("  caravan layer, no caravan: %.1f usec/frame" % none)
	var off := _cost(layer, Vector2(cam.x + 200.0 * Defs.TILE_PX, cam.y))
	print("  caravan layer off screen: %.1f usec/frame (1 caravan; best of 5 x 100 frames)" % off)
	t.check(off < 100.0, "off-screen cost %.1f usec/frame" % off)
	_go(layer, head + Vector2(Defs.WORLD_W, 0))   # the same place one lap round the world
	t.check(layer.walkers_shown == n, "drawn on the camera's copy of the world after a lap: %d" % layer.walkers_shown)
	var on := _cost(layer, Vector2(cam.x + float(Defs.WORLD_W * Defs.TILE_PX), cam.y), true)
	print("  caravan layer on screen: %.1f usec/frame (%d walkers walking; best of 5 x 100 frames)" % [on, n])
	t.check(on < 400.0, "on-screen cost %.1f usec/frame" % on)
	m[2].free()

## Best of 5 batches of 100 frames (usec per frame): the minimum is robust to other processes' load.
## `walk` advances the sim a tick per frame so the walkers really move.
func _cost(layer, cam: Vector2, walk: bool = false) -> float:
	var best := 1e9
	for b in 5:
		var usec := 0
		for i in 100:
			if walk:
				layer.sim.tick += 1
			layer.update_view(cam.x, cam.y, VP, 1.0)
			usec += layer.last_usec
		best = minf(best, usec / 100.0)
	if walk:
		layer.sim.tick -= 500
	return best

## A whole visit at the door, one tick per frame: walkers never jump (legs join up), the pool stays the
## crew size, the column parks for the swap and walks home the other way.
func scene_test_trade_view_visit_pool_bounded_and_smooth(t) -> void:
	var g := _caravan_game(t)
	if g.is_empty():
		return
	var s = g[0]
	var cv: Dictionary = g[1]
	_to(s, int(cv.t1))
	t.check(String(cv.leg) == "in", "approaching")
	var m := _make(t, s)
	var layer = m[0]
	var ys: Node2D = m[1]
	var door := Vector2(float(cv.door[0]) + 0.5, float(cv.door[1]) + 0.5)
	var crew: Array = cv.crew
	var n := int(crew[0]) + int(crew[1]) + int(crew[2])
	var last := {}
	var worst := 0.0
	var worst_at := ""
	var legs := {}
	var pool_max := 0
	var parked_moves := 0
	var frames := 0
	var prev_leg := ""
	while frames < 6000 and String(cv.leg) != "home":
		frames += 1
		s.tick += 1
		prev_leg = String(cv.leg)
		if s.tick >= s.trade.next_due:
			s.trade.step(s)
		_go(layer, door)
		if String(cv.leg) == "trade" and not legs.has("trade"):
			for k in 5:                      # look away and back: the walkers go back to the pool and come out again
				_go(layer, door + Vector2(300, 0))
				t.check(layer.walkers_shown == 0, "released when looking away")
				_go(layer, door)
		legs[String(cv.leg)] = true
		pool_max = maxi(pool_max, layer.pool_size())
		for key in layer._live:
			var w = layer._live[key]
			if last.has(key):
				var d: float = (w.node.position as Vector2).distance_to(last[key])
				if d > worst:
					worst = d
					worst_at = "%s tick %d" % [cv.leg, s.tick]
				if String(cv.leg) == "trade" and prev_leg == "trade" and d > 0.0:
					parked_moves += 1
			last[key] = w.node.position
		for key in last.keys():
			if not layer._live.has(key):
				last.erase(key)
	t.check(legs.has("in") and legs.has("trade") and legs.has("back"), "saw the visit: %s" % [legs.keys()])
	t.check(worst <= 3.0, "walkers never jump: worst %.2f px in one tick (%s)" % [worst, worst_at])
	t.check(parked_moves == 0, "parked during the swap (%d moves)" % parked_moves)
	t.check(pool_max <= n, "pool bounded by the crew: %d nodes for %d walkers over %d frames" % [pool_max, n, frames])
	t.check(ys.get_child_count() <= n, "y-sort holds %d caravan nodes" % ys.get_child_count())
	print("  caravan layer worst frame over the visit: %d usec (incl. first-sight node creation)" % layer.worst_usec)
	# a second caravan reuses the pooled nodes: run past home, send another
	_to(s, int(cv.t1) + 1)
	var p: Dictionary = s.trade.plan(s, int(cv.civ), s.tick)
	if not (p.load as Dictionary).is_empty():
		s.trade._dispatch(s, int(cv.civ), p, s.tick)
		var cv2: Dictionary = s.trade.caravans[s.trade.caravans.size() - 1]
		_to(s, int(cv2.t1))
		s.tick = int(cv2.t1) - 1
		_go(layer, door)
		t.check(layer.pool_size() <= n, "second caravan reuses the pool: %d" % layer.pool_size())
	layer.reset()
	t.check(_shown(ys).is_empty() and layer._live.is_empty(), "reset hides every walker")
	m[2].free()

## main.gd's hookup: layer after civ_layer and under the y-sort, driven by main's frame; the screen is
## `trade_screen`, modal, closed by Esc, locked until a civ is met.
func scene_test_trade_view_main_hook(t) -> void:
	var mn = load("res://game/main.gd").new()
	mn.show_title = false
	mn.save_dir = t.tmp_dir + "test_saves/"
	t.root.add_child(mn)
	t.check(mn.caravan_layer != null, "main has a caravan layer")
	t.check("trade_screen" in mn and mn.trade_screen != null, "main.trade_screen exists (menu bar slot 7 reads it)")
	if mn.caravan_layer == null or mn.trade_screen == null:
		mn.free()
		return
	t.check(mn.caravan_layer.get_parent() == mn.ysort.get_parent() and mn.caravan_layer.get_index() < mn.ysort.get_index(), "shadows under the y-sorted world")
	t.check(mn.caravan_layer.get_index() == mn.civ_layer.get_index() + 1, "right after the civ layer")
	mn._process(0.05)
	mn._process(0.05)
	t.check(mn.caravan_layer.sim == mn.sim and mn.caravan_layer.ysort == mn.ysort, "layer pulls sim + y-sort from main")
	var ts = mn.trade_screen
	t.check(not ts.menu_unlocked(), "trade locked before contact")
	t.check(ts.menu_hint() == "Meet another civilization to trade", "hint: %s" % ts.menu_hint())
	var cid: int = mn.sim.civs.civ_ids()[0]
	mn.sim.trade.meet(mn.sim, cid, "explored")
	t.check(ts.menu_unlocked(), "trade unlocked after contact")
	ts.open(mn.sim)
	t.check(ts.is_open() and mn._modal(), "open screen is modal")
	mn._update_hud()
	var before: int = mn.sim.pending_count()
	ts.command.emit(Trade.cmd_reset())
	t.check(mn.sim.pending_count() == before + 1, "a screen command reaches the sim's queue")
	mn.escape()
	t.check(not ts.is_open(), "Esc closes it")
	mn._reset_view()
	t.check(mn.caravan_layer._live.is_empty(), "reset clears the layer")
	mn.free()
