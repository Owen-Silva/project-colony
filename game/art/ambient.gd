extends Node2D
## Ambient life over the world: butterflies drifting around flowers by day, leaves falling from
## tree canopies, embers rising from campfires. Pure decoration: own seeded RNG, never touches the sim.
## Call add_butterflies / add_leaf_source / add_embers, then set `night` from the day curve.

var art
var night := false
var _rng := RandomNumberGenerator.new()
var _flies: Array = []      # [AnimatedSprite2D, home Vector2, phase, speed]
var _leaf_srcs: Array = []  # [Vector2 canopy centre, half width]
var _leaves: Array = []     # [AnimatedSprite2D, vel Vector2, life]
var _embers: Array = []     # [Vector2 source]
var _sparks: Array = []     # [Sprite2D, vel, life]
var _leaf_t := 0.0
var _ember_t := 0.0
var _t := 0.0

func setup(p_art, seed: int = 7) -> void:
	art = p_art
	_rng.seed = seed

func add_butterflies(home: Vector2, n: int) -> void:
	for i in n:
		var a := AnimatedSprite2D.new()
		a.sprite_frames = art.sprite_frames({"fly": "fx/butterfly%d" % (_rng.randi() % 3)})
		a.centered = false
		a.offset = -Vector2(art.origin("fx/butterfly0"))
		a.play("fly")
		a.frame = _rng.randi() % 4
		add_child(a)
		_flies.append([a, home + Vector2(_rng.randf_range(-24, 24), _rng.randf_range(-16, 16)), _rng.randf() * TAU, _rng.randf_range(0.6, 1.1)])

## Forget leaf + ember sources (the game re-adds the ones in view twice a second).
func clear_sources() -> void:
	_leaf_srcs.clear()
	_embers.clear()

## Remove everything (butterflies, falling leaves, sparks, sources): the game re-anchors far away.
func reset() -> void:
	clear_sources()
	for f in _flies:
		(f[0] as Node).queue_free()
	for L in _leaves:
		(L[0] as Node).queue_free()
	for S in _sparks:
		(S[0] as Node).queue_free()
	_flies.clear()
	_leaves.clear()
	_sparks.clear()

func add_leaf_source(canopy: Vector2, half_w: float) -> void:
	_leaf_srcs.append([canopy, half_w])

func add_embers(src: Vector2) -> void:
	_embers.append(src)

func _process(delta: float) -> void:
	_t += delta
	for f in _flies:
		var a: AnimatedSprite2D = f[0]
		a.visible = not night
		var ph: float = f[2] + _t * f[3]
		var home: Vector2 = f[1]
		var p := home + Vector2(sin(ph) * 22.0 + sin(ph * 2.3) * 6.0, sin(ph * 1.6) * 10.0 - absf(sin(ph * 3.1)) * 6.0)
		a.flip_h = cos(ph) < 0.0
		a.position = p.round()
	# leaves: one every ~1.2 s from a random canopy
	_leaf_t -= delta
	if _leaf_t <= 0.0 and not _leaf_srcs.is_empty():
		_leaf_t = _rng.randf_range(0.6, 1.8)
		var src: Array = _leaf_srcs[_rng.randi() % _leaf_srcs.size()]
		var a: AnimatedSprite2D = AnimatedSprite2D.new()
		a.sprite_frames = art.sprite_frames({"fall": "fx/leaf%d" % (1 if _rng.randf() < 0.3 else 0)})
		a.centered = true
		a.play("fall")
		a.position = (src[0] as Vector2) + Vector2(_rng.randf_range(-src[1], src[1]), _rng.randf_range(-6, 6))
		add_child(a)
		_leaves.append([a, Vector2(_rng.randf_range(4, 12), _rng.randf_range(10, 16)), _rng.randf_range(2.5, 4.0)])
	for i in range(_leaves.size() - 1, -1, -1):
		var L: Array = _leaves[i]
		var a: AnimatedSprite2D = L[0]
		L[2] -= delta
		a.position += Vector2((L[1] as Vector2).x * sin(_t * 2.0 + i), (L[1] as Vector2).y) * delta
		a.modulate.a = clampf(L[2], 0.0, 1.0)
		if L[2] <= 0.0:
			a.queue_free(); _leaves.remove_at(i)
	# embers
	_ember_t -= delta
	if _ember_t <= 0.0 and not _embers.is_empty():
		_ember_t = 0.12 if night else 0.3
		var src: Vector2 = _embers[_rng.randi() % _embers.size()]
		var s: Sprite2D = art.make_sprite("fx/spark")
		s.position = src + Vector2(_rng.randf_range(-4, 4), -6)
		add_child(s)
		_sparks.append([s, Vector2(_rng.randf_range(-6, 6), _rng.randf_range(-30, -18)), _rng.randf_range(0.6, 1.2)])
	for i in range(_sparks.size() - 1, -1, -1):
		var S: Array = _sparks[i]
		var s: Sprite2D = S[0]
		S[2] -= delta
		s.position += (S[1] as Vector2) * delta + Vector2(sin(_t * 9.0 + i) * 0.3, 0)
		s.modulate.a = clampf(S[2] * 1.5, 0.0, 1.0)
		if S[2] <= 0.0:
			s.queue_free(); _sparks.remove_at(i)
