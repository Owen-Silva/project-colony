extends RefCounted
## Lane look-lk6: the title screen's living layers in the game view (game/art/ambient.gd): birds with ground
## shadows, campfire smoke, the dawn mist hook and the wind hook. Each layer is one canvas item drawing from one
## baked atlas with capped counts and its own RNG; nothing reads or writes the sim. The ambient node is stepped by
## hand (its own _process off) so every check is deterministic.

const Ambient = preload("res://game/art/ambient.gd")
const Art = preload("res://game/art/art.gd")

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
	for k in 1200:                      # 120 s of day
		a._process(0.1)
		most = maxi(most, a._flocks.size())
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
	t.check(a.flocks_spawned >= 3, "flocks cross by day (%d in 120 s)" % a.flocks_spawned)
	t.check(most >= 1 and most <= Ambient.FLOCKS_MAX, "at most %d flocks at once (%d)" % [Ambient.FLOCKS_MAX, most])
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
				ok = ok or (absf(c.x - s.x) <= 6.0 and c.y <= s.y - 6.0 and c.y >= s.y - 8.0 - Ambient.SMOKE_RISE - 2.0)
			near = near and ok and float(it[2]) > 0.0 and float(it[2]) <= Ambient.SMOKE_ALPHA
	t.check(a._smoke_ci.visible, "smoke shows with ember sources")
	t.check(near, "every puff rises from one of the first %d ember sources (calm: straight up)" % Ambient.SMOKE_COLS)
	t.check(most > 0 and most <= Ambient.SMOKE_COLS * Ambient.SMOKE_PUFFS, "puffs capped at %d (most %d)" % [Ambient.SMOKE_COLS * Ambient.SMOKE_PUFFS, most])
	t.check(a.stats().smoke_cols == Ambient.SMOKE_COLS, "columns capped at %d" % Ambient.SMOKE_COLS)
	t.check(_items(a) - items0 == a._sparks.size(), "no per-puff nodes (only the sparks, as before)")
	a.night = true
	a._process(0.1)
	t.check(not a.smoke_items().is_empty(), "smoke day and night")
	a.clear_sources()
	a._process(0.1)
	t.check(a.smoke_items().is_empty() and not a._smoke_ci.visible, "sources gone, smoke gone")
	a.queue_free()
