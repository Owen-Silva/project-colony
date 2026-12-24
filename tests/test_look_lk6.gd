extends RefCounted
## Lane look-lk6: the title screen's living layers in the game view (game/art/ambient.gd): birds with ground
## shadows, campfire smoke, the dawn mist hook and the wind hook. Each layer is one canvas item drawing from one
## baked atlas with capped counts and its own RNG; nothing reads or writes the sim. The ambient node is stepped by
## hand (its own _process off) so every check is deterministic.

const Ambient = preload("res://game/art/ambient.gd")
const Art = preload("res://game/art/art.gd")
const Px = preload("res://game/art/px.gd")
const ColonyView = preload("res://game/colony_view.gd")

## A fresh ambient at the root (identity transform: the view rect is the root viewport), stepped by hand.
static func _amb(t, seed := 11) -> Node2D:
	var a: Node2D = Ambient.new()
	t.root.add_child(a)
	a.set_process(false)
	a.setup(Art.get_set(), seed)
	return a

static func _step(a, secs: float, dt := 0.1) -> void:
	for i in int(round(secs / dt)):
		a._process(dt)

## Nodes under the ambient that are not per-particle sprites (the layer canvas items + the weather item).
static func _items(a) -> int:
	var n := 0
	for c in a.get_children():
		if not (c is Sprite2D or c is AnimatedSprite2D):
			n += 1
	return n

# --- birds -----------------------------------------------------------------------------------------------------

func scene_test_lk6_birds_fly_capped_with_shadows(t) -> void:
	Ambient.reset_layers()
	var a := _amb(t)
	var items0 := _items(a)
	var most := 0
	var shadow_ok := true
	var per_flock_ok := true
	var early := 0                      # flocks started in the first minute
	var gone := 0                       # flocks that crossed the view and left
	var up := 0
	for k in 4800:                      # 40 min of day in 0.5 s steps (29 px of flight each)
		a._process(0.5)
		if k < 118:
			early = a.flocks_spawned
		gone += 1 if a._flocks.size() < up else 0
		up = a._flocks.size()
		most = maxi(most, up)
		for fl in a._flocks:
			per_flock_ok = per_flock_ok and int(fl[2]) >= Ambient.FLOCK_BIRDS.x and int(fl[2]) <= Ambient.FLOCK_BIRDS.y
		var its: Array = a.bird_items()
		var nb: int = a.stats().birds
		shadow_ok = shadow_ok and its.size() == 2 * nb
		if nb > 0:
			# the first half are shadows (atlas cells 3-5), down-right of their birds (light from the top left)
			var sh: Rect2 = its[0][0]
			var bd: Rect2 = its[nb][0]
			shadow_ok = shadow_ok and (its[0][1] as Rect2).position.x >= 3 * Ambient.BIRD_CELL.x \
				and (its[nb][1] as Rect2).position.x < 3 * Ambient.BIRD_CELL.x and sh.position.x > bd.position.x and sh.position.y > bd.position.y
	t.check(a.flocks_spawned >= 40 * 60 / 480 - 1 and a.flocks_spawned <= 40 * 60 / 240 + 1, "a flock every 4-8 minutes by day (%d in 40 min)" % a.flocks_spawned)
	t.check(early == 0, "no flock in the first minute (%d)" % early)
	t.check(most == 1, "never more than one flock at once (%d)" % most)
	t.check(gone >= a.flocks_spawned - 1, "each flock crosses and leaves (%d of %d gone)" % [gone, a.flocks_spawned])
	t.check(per_flock_ok, "2-5 birds per flock")
	t.check(shadow_ok, "one ground shadow per bird, drawn first, down-right of it")
	t.check(_items(a) == items0, "no per-bird nodes (canvas items %d -> %d)" % [items0, _items(a)])
	a.queue_free()

func scene_test_lk6_no_birds_at_night_or_storm(t) -> void:
	Ambient.reset_layers()
	var a := _amb(t)
	t.check(a.spawn_flock(), "a flock can start by day")
	a.night = true                      # colony_view: night = is_night() or storm_t > 0
	a._process(0.1)
	t.check(a._flocks.is_empty() and not a._birds_ci.visible, "night / storm clears the flocks")
	t.check(not a.spawn_flock(), "no flock starts at night or in a storm")
	_step(a, 60.0)
	t.check(a.flocks_spawned == 1 and a._flocks.is_empty(), "none all night (%d spawned)" % a.flocks_spawned)
	a.night = false
	a.weather = "downpour"
	t.check(not a.spawn_flock(), "heavy weather grounds them")
	a.weather = ""
	t.check(a.spawn_flock(), "back by day")
	a.queue_free()

# --- smoke -----------------------------------------------------------------------------------------------------

func scene_test_lk6_smoke_only_from_ember_sources_capped(t) -> void:
	Ambient.reset_layers()
	var a := _amb(t)
	a._process(0.1)
	t.check(a.smoke_items().is_empty() and not a._smoke_ci.visible, "no ember source, no smoke")
	var srcs: Array = []
	for i in 20:                        # more fires than the cap
		srcs.append(Vector2(40 + 50 * i, 300 + (i % 3) * 20))
	for s in srcs:
		a.add_embers(s)
	var items0 := _items(a)
	var near := true
	var most := 0
	for k in 100:                       # 10 s: every puff phase
		a._process(0.1)
		var its: Array = a.smoke_items()
		most = maxi(most, its.size())
		for it in its:
			var c: Vector2 = (it[0] as Rect2).get_center()
			var ok := false
			for j in Ambient.SMOKE_COLS:     # only the first SMOKE_COLS sources smoke
				var s: Vector2 = srcs[j]
				ok = ok or (absf(c.x - s.x) <= 6.0 and c.y <= s.y - Ambient.SMOKE_BASE + 2.0 \
						and c.y >= s.y - Ambient.SMOKE_BASE - Ambient.SMOKE_RISE - 2.0)
			near = near and ok and float(it[2]) > 0.0 and float(it[2]) <= Ambient.SMOKE_ALPHA
	t.check(a._smoke_ci.visible, "smoke shows with ember sources")
	t.check(near, "every puff rises from one of the first %d ember sources (calm: straight up)" % Ambient.SMOKE_COLS)
	t.check(most > 0 and most <= Ambient.SMOKE_COLS * Ambient.SMOKE_PUFFS, "puffs capped at %d (most %d)" % [Ambient.SMOKE_COLS * Ambient.SMOKE_PUFFS, most])
	t.check(a.stats().smoke_cols == Ambient.SMOKE_COLS, "columns capped at %d" % Ambient.SMOKE_COLS)
	t.check(_items(a) == items0, "no per-puff nodes (the sparks stay sprites, as before)")
	a.night = true
	a._process(0.1)
	t.check(not a.smoke_items().is_empty(), "smoke day and night")
	a.clear_sources()
	a._process(0.1)
	t.check(a.smoke_items().is_empty() and not a._smoke_ci.visible, "sources gone, smoke gone")
	a.queue_free()

# --- dawn mist -------------------------------------------------------------------------------------------------

func test_lk6_mist_window_follows_the_clock(t) -> void:
	t.check(Ambient.mist_for_time(0.0) == 1.0 and Ambient.mist_for_time(0.98) == 1.0 and Ambient.mist_for_time(1.0) == 1.0, "full mist at sunrise")
	for f in [0.15, 0.2, 0.35, 0.5, 0.69, 0.75, 0.85, 0.899]:
		t.check(Ambient.mist_for_time(f) == 0.0, "no mist at day fraction %.3f" % f)
	var m1 := Ambient.mist_for_time(0.06)
	var m2 := Ambient.mist_for_time(0.1)
	t.check(m1 < 1.0 and m1 > m2 and m2 > 0.0, "thins through the morning (%.2f > %.2f)" % [m1, m2])
	var m0 := Ambient.mist_for_time(0.93)
	t.check(m0 > 0.0 and m0 < 1.0, "thickens over the last minute of the night (%.2f)" % m0)

## A cell whose shape hash is the top one (rand01 = 1.0 exactly) still gets a bank.
## Red before: its index was one past the last bank, so no mist was drawn while the cell was in view, with an error a frame.
func scene_test_lk6_mist_bank_at_the_top_hash(t) -> void:
	Ambient.reset_layers()
	var a := _amb(t)
	var cell := Vector2i(-1, -1)
	for i in 4000000:
		var p := Vector2i(i % 2048, i / 2048)
		if Px.rand01(p.x, p.y, 5117) >= 1.0 and Px.rand01(p.x, p.y, 5113) < Ambient.MIST_DENSITY[Ambient.MistKind.SHORE_WATER]:
			cell = p
			break
	t.check(cell.x >= 0, "a cell with the top hash")
	a.mist_auto = false
	a.mist_amount = 1.0
	a.add_mist_cell(Vector2(48, 48), cell, Ambient.MistKind.SHORE_WATER)
	a._mist_step()
	t.check(a._mist_banks.size() == 1 and int(a._mist_banks[0][1]) == Ambient.MIST_SIZES.size() - 1, "cell %s takes the last bank" % cell)
	var its = a.mist_items()
	t.check(its is Array and its.size() == 1, "and it is drawn")
	a.queue_free()

func scene_test_lk6_mist_banks_capped_only_in_window(t) -> void:
	Ambient.reset_layers()
	var a := _amb(t)
	var items0 := _items(a)
	a.day_frac = 0.0
	for cy in 12:
		for cx in 20:
			var c := Vector2(cx * 96 + 48, cy * 96 + 48)
			a.add_mist_cell(c, Vector2i(cx, cy), Ambient.MistKind.SHORE_WATER)
			a.add_mist_cell(c + Vector2(5000, 0), Vector2i(cx + 100, cy), Ambient.MistKind.NONE)
	a._process(0.1)
	var its: Array = a.mist_items()
	t.check(a.mist_amount == 1.0 and a._mist_ci.visible, "dawn: full mist, layer shown")
	t.check(its.size() > 10 and its.size() <= Ambient.MIST_CAP, "banks capped at %d (got %d)" % [Ambient.MIST_CAP, its.size()])
	var inside := true
	for it in its:
		var c: Vector2 = (it[0] as Rect2).get_center()
		inside = inside and c.x >= 48 - 42 and c.x <= 19 * 96 + 48 + 42 and c.y >= 48 - 24 and c.y <= 11 * 96 + 48 + 24
	t.check(inside, "banks only at the offered cells (never a MistKind.NONE one)")
	t.check(_items(a) == items0, "no per-bank nodes")
	a.day_frac = 0.1
	a._process(0.1)
	var thin: Array = a.mist_items()
	var s0 := 0.0
	var s1 := 0.0
	for it in its:
		s0 += float(it[2])
	for it in thin:
		s1 += float(it[2])
	t.check(thin.size() > 0 and thin.size() <= its.size() and s1 < s0, "mid-morning: thinner (%d banks, alpha %.1f -> %.1f)" % [thin.size(), s0, s1])
	for f in [0.2, 0.5, 0.8]:
		a.day_frac = f
		a._process(0.1)
		t.check(a.mist_amount == 0.0 and a.mist_items().is_empty() and not a._mist_ci.visible, "no mist at day fraction %.1f" % f)
	a.day_frac = 0.0
	a.storm = true
	a._process(0.1)
	t.check(a.mist_amount == 0.0 and a.mist_items().is_empty(), "no mist in a storm")
	a.storm = false
	a.mist_auto = false
	a.mist_amount = 0.4
	a.day_frac = 0.5
	a._process(0.1)
	t.check(a.mist_amount == 0.4 and not a.mist_items().is_empty(), "the hook: mist_auto off keeps a set mist_amount")
	a.clear_sources()
	a._process(0.1)
	t.check(a.mist_items().is_empty() and not a._mist_ci.visible, "sources gone, mist gone")
	a.queue_free()

# --- wind --------------------------------------------------------------------------------------------------------

func scene_test_lk6_wind_hook_leaves_and_smoke_follow(t) -> void:
	Ambient.reset_layers()
	var calm := _amb(t)
	var windy := _amb(t)
	t.check(calm.wind_vec() == Vector2.ZERO and calm.wind_strength == 0.0, "default calm")
	for a in [calm, windy]:
		a.add_leaf_source(Vector2(300, 200), 14.0)
		a.add_embers(Vector2(500, 400))
	_step(calm, 3.0)
	_step(windy, 3.0)
	var same: bool = calm._leaves.size() == windy._leaves.size()
	for i in calm._leaves.size():
		same = same and (calm._leaves[i][0] as Node2D).position == (windy._leaves[i][0] as Node2D).position
	t.check(same and not calm._leaves.is_empty(), "calm: leaves fall exactly the same (hook adds nothing)")
	windy.set_wind(Vector2(1, 0), 1.0)
	t.check(windy.wind_vec().is_equal_approx(Vector2(Ambient.WIND_PX, 0)), "set_wind: direction x strength")
	_step(calm, 2.0)
	_step(windy, 2.0)
	var down: bool = calm._leaves.size() == windy._leaves.size()
	for i in calm._leaves.size():
		down = down and (windy._leaves[i][0] as Node2D).position.x > (calm._leaves[i][0] as Node2D).position.x
	t.check(down, "wind: every leaf drifts downwind of where it falls when calm")
	var sc: Array = calm.smoke_items()
	var sw: Array = windy.smoke_items()
	var lean := sc.size() == sw.size() and not sc.is_empty()
	var top := 0.0
	for i in sc.size():
		var dx := (sw[i][0] as Rect2).position.x - (sc[i][0] as Rect2).position.x
		lean = lean and dx >= 0.0 and (sw[i][0] as Rect2).position.y == (sc[i][0] as Rect2).position.y
		top = maxf(top, dx)
	t.check(lean and top > 20.0, "wind: smoke leans downwind, more the higher (top %.0f px)" % top)
	windy.set_wind(Vector2.ZERO, 0.7)
	t.check(windy.wind_vec() == Vector2.ZERO, "zero direction = calm")
	calm.queue_free()
	windy.queue_free()

# --- all layers ----------------------------------------------------------------------------------------------------

## Feed one ambient every source kind (a dawn town: fires, canopies, mist cells) and run it.
static func _feed(a, secs: float) -> void:
	a.day_frac = 0.01
	for i in 3:
		a.add_embers(Vector2(200 + 180 * i, 420))
		a.add_leaf_source(Vector2(150 + 200 * i, 250), 14.0)
	for cy in 6:
		for cx in 10:
			a.add_mist_cell(Vector2(cx * 96 + 48, cy * 96 + 48), Vector2i(cx, cy), Ambient.MistKind.SHORE_LAND)
	_step(a, secs - 5.0)
	a.spawn_flock()                     # the first flock of its own comes after 1-3 min
	_step(a, 5.0)

func scene_test_lk6_one_item_per_layer_toggles_same_seed(t) -> void:
	Ambient.reset_layers()
	var a := _amb(t)
	var items0 := _items(a)
	var layer_nodes := [a._mist_ci, a._smoke_ci, a._birds_ci]
	var own := true
	for n in layer_nodes:
		own = own and n != null and n.get_parent() == a and n.get_child_count() == 0
	t.check(own and layer_nodes[0] != layer_nodes[1] and layer_nodes[1] != layer_nodes[2], "one canvas item per layer, no children")
	_feed(a, 60.0)
	var st: Dictionary = a.stats()
	t.check(st.flocks_spawned > 0 and st.smoke_puffs > 0 and st.mist_banks > 0, "all three layers draw at dawn (%s)" % str(st))
	t.check(_items(a) == items0, "no layer adds nodes as it runs (%d -> %d)" % [items0, _items(a)])
	# same seed, same inputs -> the same frame; another seed -> other birds
	var b := _amb(t)
	_feed(b, 60.0)
	t.check(a.bird_items() == b.bird_items() and a.smoke_items() == b.smoke_items() and a.mist_items() == b.mist_items(), "same seed = same frame")
	var c := _amb(t, 12)
	_feed(c, 60.0)
	t.check(a.smoke_items() == c.smoke_items() and a.mist_items() == c.mist_items(), "smoke / mist hash from the fire / cell, not the seed")
	# toggles (the bench's --amb=<set>)
	for spec in ["none", "smoke", "birds,mist", "all"]:
		Ambient.apply_set(spec)
		a._process(0.1)
		if spec != "none":
			a.bench_flock()
		var want := {"birds": spec == "all" or spec.contains("birds"), "smoke": spec == "all" or spec == "smoke", "mist": spec == "all" or spec.contains("mist")}
		var got := {"birds": not a._flocks.is_empty(), "smoke": not a.smoke_items().is_empty(), "mist": not a.mist_items().is_empty()}
		t.check(got == want and a._smoke_ci.visible == want.smoke and a._mist_ci.visible == want.mist, "--amb=%s: drawn %s" % [spec, str(got)])
		if spec == "none":
			t.check(not a.spawn_flock(), "--amb=none: no flock can start")
	Ambient.reset_layers()
	t.check(Ambient.layer_on == {"birds": Ambient.BIRDS_ON, "smoke": Ambient.SMOKE_ON, "mist": Ambient.MIST_ON}, "reset_layers: shipped defaults")
	for n in [a, b, c]:
		n.queue_free()

# --- look-lk6-mist: the mist lies under the y-sorted world ------------------------------------------------------

## Owen 12-19 ("Roofs poke through"): colony_view.attach moves the mist's one canvas item into the world root, just
## under the y-sorted root (over the ground shadows), so trees, roofs and cranes rise out of it; smoke and birds stay
## in the ambient layer above. The banks still draw in the ambient node's px and the item goes when the ambient goes.
func scene_test_lk6_mist_lies_under_the_ysort_world(t) -> void:
	Ambient.reset_layers()
	var world := Node2D.new()
	t.root.add_child(world)
	var shadows := Node2D.new()
	world.add_child(shadows)
	var ysort := Node2D.new()
	ysort.y_sort_enabled = true
	world.add_child(ysort)
	var amb_layer := Node2D.new()
	world.add_child(amb_layer)
	var cv = ColonyView.new()
	cv.attach(ysort, shadows, amb_layer)
	var a: Node2D = cv.ambient
	a.set_process(false)
	var m: Node2D = a._mist_ci
	t.check(m.get_parent() == world and m.get_index() == ysort.get_index() - 1 and m.get_index() > shadows.get_index(), "the mist item sits just under the y-sort root, over the shadows (%d < %d < %d)" % [shadows.get_index(), m.get_index(), ysort.get_index()])
	t.check(m.z_index == 0 and m.z_as_relative and m.get_child_count() == 0 and m.name == "AmbientMist", "one plain item at the world's z")
	t.check(a._smoke_ci.get_parent() == a and a._birds_ci.get_parent() == a and amb_layer.get_index() > ysort.get_index(), "smoke and birds stay in the ambient layer, above the world")
	a.position = Vector2(300, -120)
	t.check(a.mist_xform() == Transform2D(0.0, Vector2(300, -120)), "the banks still draw in the ambient node's px (%s)" % str(a.mist_xform()))
	a.day_frac = 0.0
	for cy in 2:
		for cx in 10:
			a.add_mist_cell(Vector2(cx * 96 + 48, cy * 96 + 48), Vector2i(cx, cy), Ambient.MistKind.SHORE_WATER)
	a._process(0.1)
	t.check(m.visible and not a.mist_items().is_empty(), "dawn: the moved mist still draws (%d banks)" % a.mist_items().size())
	a.day_frac = 0.2
	a._process(0.1)
	t.check(not m.visible and a.mist_items().is_empty(), "mid-morning: gone")
	a.free()
	t.check(m.is_queued_for_deletion(), "the mist item goes with the ambient")
	cv.free()
	world.queue_free()
