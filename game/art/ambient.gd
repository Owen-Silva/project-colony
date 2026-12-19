extends Node2D
## Ambient life over the world: butterflies drifting around flowers by day, leaves falling from
## tree canopies, embers rising from campfires. Pure decoration: own seeded RNG, never touches the sim.
## Call add_butterflies / add_leaf_source / add_embers, then set `night` from the day curve.
## Weather (gen 2 planets): `view_biome` (set by chunk_renderer from the tile under the camera) picks the
## biome's STORM kind (sim/biomes/biome_defs.gd): rain, snow, dust, ash, leaves... drawn as at most WX_CAP
## world-anchored pixel particles over the visible rect. TEMPERATE (every gen 1 world) has none.

const Biomes = preload("res://sim/biomes/biome_defs.gd")
const WX_CAP := 160
## kind -> [particles per 10k px^2, velocity px/s, colour, shape (0 streak, 1 dot, 2 flake, 3 blob, 4 rising)]
const WX := {
	"rain": [2.4, Vector2(-40, 260), Color(0.72, 0.82, 0.95, 0.45), 0],
	"downpour": [3.2, Vector2(-70, 360), Color(0.68, 0.78, 0.92, 0.5), 0],
	"snow": [2.0, Vector2(-8, 34), Color(1, 1, 1, 0.85), 2],
	"blizzard": [3.2, Vector2(-150, 70), Color(0.95, 0.97, 1, 0.8), 2],
	"sandstorm": [3.0, Vector2(-190, 18), Color(0.86, 0.72, 0.48, 0.55), 1],
	"dust": [1.5, Vector2(-120, 10), Color(0.78, 0.62, 0.45, 0.45), 1],
	"wind": [0.45, Vector2(-220, 6), Color(0.95, 0.95, 0.9, 0.3), 0],
	"ashfall": [1.6, Vector2(-12, 26), Color(0.42, 0.4, 0.4, 0.75), 1],
	"grass_fire": [0.35, Vector2(8, -40), Color(1.0, 0.62, 0.22, 0.85), 4],
	"fog": [0.08, Vector2(-10, 0), Color(0.9, 0.92, 0.95, 0.07), 3],
	"leaf_storm": [0.8, Vector2(-90, 45), Color(0.82, 0.45, 0.16, 0.9), 2],
	"petal_storm": [0.8, Vector2(-60, 30), Color(0.98, 0.72, 0.82, 0.9), 2],
}

static var view_biome := 0     # Biomes.B biome id under the camera (not a set slot or material row; 0 = TEMPERATE: no weather)

## Lane look-lk6: the title screen's living layers in the game (birds + ground shadows, campfire smoke, dawn mist),
## each one canvas item drawing from one small baked atlas, each with its own RNG (so butterflies, leaves and sparks
## keep the exact sequence they had). Owen: a graphics setting only if a layer costs FPS, so a layer that fails the
## LOOK BENCH gate ships OFF here (static flag, no settings UI); `--amb=` still turns it on for the bench.
const BIRDS_ON := true
const SMOKE_ON := true
const MIST_ON := true
const LAYERS := ["birds", "smoke", "mist"]
static var layer_on := {"birds": BIRDS_ON, "smoke": SMOKE_ON, "mist": MIST_ON}
static var _args_read := false

## The bench / shot switch, user arg --amb=<birds,smoke,mist | all | none>, read once per run (tests set layer_on).
static func read_args() -> void:
	if _args_read:
		return
	_args_read = true
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--amb="):
			apply_set(a.trim_prefix("--amb="))

## "all" = every layer on (also one shipped OFF), "none" = none, else the comma list.
static func apply_set(spec: String) -> void:
	var want := spec.split(",", false)
	for k in LAYERS:
		layer_on[k] = spec == "all" or want.has(k)

static func reset_layers() -> void:
	layer_on = {"birds": BIRDS_ON, "smoke": SMOKE_ON, "mist": MIST_ON}

var weather := ""              # the STORM kind drawn now ("" = none)
var _wx: Node2D                # one canvas item draws every particle (one draw call)
var _wp := PackedVector2Array()   # particle positions (this node's local px)
var _wf := PackedFloat32Array()   # per-particle speed factor 0.7-1.3 (and phase)
var _wrect := Rect2()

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
	read_args()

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
	_wp.clear()
	_wf.clear()

func add_leaf_source(canopy: Vector2, half_w: float) -> void:
	_leaf_srcs.append([canopy, half_w])

func add_embers(src: Vector2) -> void:
	_embers.append(src)

func _process(delta: float) -> void:
	_t += delta
	if view_biome != 0 or weather != "":
		_weather(delta)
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

## Biome weather: keep up to WX_CAP particles inside the visible rect (wrapped into it, so they stay world-anchored
## while the camera moves) and draw them in one pass. Count = density x visible area, so zooming out stays capped.
func _weather(delta: float) -> void:
	var kind := ""
	if view_biome > 0 and view_biome < Biomes.STORM.size():
		kind = Biomes.STORM[view_biome]
	if not WX.has(kind):
		kind = ""
	if kind != weather:
		weather = kind
		_wp.clear()
		_wf.clear()
	if weather == "":
		if _wx != null:
			_wx.visible = false
		return
	var vp := get_viewport()
	if vp == null:
		return
	if _wx == null:
		_wx = Node2D.new()
		_wx.z_index = 1
		_wx.draw.connect(_draw_weather)
		add_child(_wx)
	_wx.visible = true
	var r := (get_global_transform().affine_inverse() * get_canvas_transform().affine_inverse()) * Rect2(Vector2.ZERO, vp.get_visible_rect().size)
	r = r.grow(16.0)
	if r.size.x < 2.0 or r.size.y < 2.0:
		return
	_wrect = r
	var spec: Array = WX[weather]
	var n := mini(WX_CAP, int(r.get_area() / 10000.0 * float(spec[0])))
	while _wp.size() < n:
		_wp.append(Vector2(r.position.x + _rng.randf() * r.size.x, r.position.y + _rng.randf() * r.size.y))
		_wf.append(_rng.randf_range(0.7, 1.3))
	if _wp.size() > n:
		_wp.resize(n)
		_wf.resize(n)
	var v: Vector2 = spec[1]
	var sway: bool = spec[3] == 2
	for i in _wp.size():
		var p := _wp[i] + v * (delta * _wf[i])
		if sway:
			p.x += sin(_t * 2.0 + _wf[i] * 20.0) * 14.0 * delta
		p.x = r.position.x + fposmod(p.x - r.position.x, r.size.x)
		p.y = r.position.y + fposmod(p.y - r.position.y, r.size.y)
		_wp[i] = p
	_wx.queue_redraw()

func _draw_weather() -> void:
	if weather == "":
		return
	var spec: Array = WX[weather]
	var c: Color = spec[2]
	var dir: Vector2 = (spec[1] as Vector2).normalized()
	var shape: int = spec[3]
	for i in _wp.size():
		var p := _wp[i].round()
		var f := _wf[i]
		match shape:
			0:
				_wx.draw_line(p, (p - dir * (4.0 + 5.0 * f)).round(), c, 1.0)
			1:
				_wx.draw_rect(Rect2(p, Vector2(2, 1) if f > 1.0 else Vector2.ONE), c)
			2:
				_wx.draw_rect(Rect2(p, Vector2(2, 2) if f > 0.85 else Vector2.ONE), c)
			3:
				_wx.draw_circle(p, 40.0 + 40.0 * f, c)
			4:
				_wx.draw_rect(Rect2(p, Vector2(1, 2)), c.lerp(Color(1.0, 0.9, 0.4, c.a), f - 0.7))
