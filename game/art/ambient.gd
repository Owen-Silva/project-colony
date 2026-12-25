extends Node2D
## Ambient life over the world: butterflies drifting around flowers by day, leaves falling from
## tree canopies, embers rising from campfires. Pure decoration: own seeded RNG, never touches the sim.
## Call add_butterflies / add_leaf_source / add_embers, then set `night` from the day curve.
## Weather (gen 2 planets): `view_biome` (set by chunk_renderer from the tile under the camera) picks the
## biome's STORM kind (sim/biomes/biome_defs.gd): rain, snow, dust, ash, leaves... drawn as at most WX_CAP
## world-anchored pixel particles over the visible rect. TEMPERATE (every gen 1 world) has none.

const Biomes = preload("res://sim/biomes/biome_defs.gd")
const Px = preload("res://game/art/px.gd")
const P = preload("res://game/art/palette.gd")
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

const REAL_WX := ["rain", "downpour", "snow", "blizzard", "sandstorm", "fog"]   # weather a day can bring: live weather draws these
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

## Birds: the title's gull (ui/home/designs/valley_dawn/valley_art.gd BIRD, copied here: ui/home is read only),
## 3 flap frames, front-on so it never flips. Same size as the title (its world is 32 px tiles too).
const BIRD := [
	["X.............X",
	 "XX...........XX",
	 ".XX.........XX.",
	 "..XXX.....XXX..",
	 "....XXX.XXX....",
	 ".....XXXXX.....",
	 "......XXX......",
	 ".......X......."],
	["...............",
	 "...............",
	 ".XXX.......XXX.",
	 "XXXXXX...XXXXXX",
	 "...XXXXXXXXX...",
	 "......XXX......",
	 ".......X.......",
	 "..............."],
	["...............",
	 "...............",
	 "......XXX......",
	 "...XXXXXXXXX...",
	 ".XXXX.XXX.XXXX.",
	 "XX.....X.....XX",
	 "X.............X",
	 "..............."],
]
const BIRD_CELL := Vector2(17, 10)      # a 15x8 frame + its 1 px outline
const FLOCKS_MAX := 1                   # flocks in the air at once (a rare sight)
const FLOCK_BIRDS := Vector2i(2, 5)     # birds per flock (a V)
const BIRD_SPEED := 58.0                # px/s, the title's crossing speed
const BIRD_FIRST := Vector2(60.0, 180.0)   # s until the first flock (1-3 min), then BIRD_EVERY between flocks
const BIRD_EVERY := Vector2(240.0, 480.0)  # s: one every 4-8 min, so each is long gone before the next
const BIRD_SHADOW := Vector2(22, 40)    # light from the top left: the ground shadow falls down-right (title SHADOW_OFF)
const BIRD_GROUNDED := ["downpour", "blizzard", "sandstorm", "ashfall", "grass_fire"]   # heavy weather: no flocks
static var _bird_tex: ImageTexture      # one atlas: 3 gull frames, then their 3 ground shadows

## Smoke: the title's campfire smoke (valley_world.gd _draw_smoke), thinner: puffs rise from every ember source,
## grow, drift and fade with height, day and night. Stateless (phase from the fire's spot): nothing is kept per puff.
const SMOKE_R := [2, 3, 5, 7]           # puff radii: small at the fire, spreading as they rise
const SMOKE_COLS := 12                  # columns drawn at most (sources past it keep their embers only)
const SMOKE_PUFFS := 8                  # puffs per column
const SMOKE_RISE := 64.0                # px a puff rises before it is gone
const SMOKE_CYCLE := 6.5                # s a puff takes to rise
const SMOKE_ALPHA := 0.62
const SMOKE_BASE := 14.0                # px above the ember source the column starts: clear of the flame's tip
const SMOKE_FADE_IN := 0.16             # share of the rise a puff takes to show (hot smoke is clear at the flame)
static var _smoke_tex: ImageTexture     # one atlas: a cel-shaded puff per radius
static var _smoke_src: Array = []       # its Rect2 per radius

## Dawn mist: low banks near water (thickest along the shore, a few over open water) and a few over open low ground,
## from the last minute of the night until mid-morning. `mist_amount` (0..1) is the hook: ambient sets it from the
## time of day (mist_auto); anything may set it with mist_auto off. Cells come from the view (add_mist_cell, 2x/s).
enum MistKind { NONE, SHORE_WATER, SHORE_LAND, OPEN_WATER, FIELD }
const MIST_CELL := 96.0                 # px per source cell (3 tiles): one bank at most per cell
const MIST_CAP := 40                    # banks drawn at most (the longest-lasting ones are kept)
const MIST_DENSITY := [0.0, 0.6, 0.5, 0.16, 0.1]   # chance a cell holds a bank, by MistKind
const MIST_IN := [0.90, 0.96]          # day fraction: thickening over the last minute of the night
const MIST_OUT := [0.03, 0.15]          # thinning from just after sunrise to mid-morning (none from 0.15; float64, exact)
const MIST_SIZES := [Vector2i(112, 22), Vector2i(88, 18), Vector2i(64, 14), Vector2i(100, 16)]
static var _mist_tex: ImageTexture      # one atlas: a bank per MIST_SIZES entry
static var _mist_src: Array = []        # its Rect2 per bank shape

## Wind: a direction + strength hook (set_wind) that falling leaves and smoke follow (and the mist leans with);
## default calm, which leaves everything exactly as before. Biome weather keeps its own per-kind wind.
const WIND_PX := 24.0                   # px/s a leaf drifts in a full-strength wind

var weather := ""              # the STORM kind drawn now ("" = none)
var live_weather := false      # the world has live weather: REAL_WX is not decoration there (colony_view sets it)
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

var _mist_ci: Node2D             # lane look-lk6: one canvas item draws every mist bank
var _smoke_ci: Node2D            # lane look-lk6: one canvas item draws every smoke puff
var _birds_ci: Node2D            # lane look-lk6: one canvas item draws every bird and its shadow
var _brng := RandomNumberGenerator.new()
var _flocks: Array = []          # [head Vector2, dir Vector2, birds int, phase float, height 0.8-1.2]
var _bird_t := 0.0
var flocks_spawned := 0
var day_frac := 0.35             # day_time / DAY_TICKS (0 = sunrise); colony_view sets it each frame
var storm := false               # a storm is on (no mist)
var mist_auto := true            # ambient sets mist_amount from day_frac (off: whoever sets it keeps it)
var mist_amount := 0.0           # the mist hook, 0..1
var _mist_cells: Array = []      # [local Vector2, world cell Vector2i, MistKind] with a bank (density passed)
var _mist_banks: Array = []      # the drawn ones: [base Vector2, shape int, lasting h float, phase float]
var _mist_dirty := false
var wind_dir := Vector2.RIGHT    # the wind hook: unit direction it blows toward
var wind_strength := 0.0         # 0 calm .. 1 strong

func setup(p_art, seed: int = 7) -> void:
	art = p_art
	_rng.seed = seed
	read_args()
	_brng.seed = seed * 7919 + 1                 # own RNG: the butterflies / leaves / sparks sequence stays as it was
	_bird_t = _brng.randf_range(BIRD_FIRST.x, BIRD_FIRST.y)
	_mist_ci = _layer_item(0, _draw_mist)        # first: under the smoke and every other ambient thing
	_smoke_ci = _layer_item(0, _draw_smoke)      # before any butterfly / leaf / spark node: the sparks glow over it
	_birds_ci = _layer_item(2, _draw_birds)      # above sparks and weather; shadows drawn first, under the birds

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
	if not _mist_cells.is_empty():
		_mist_cells.clear()
		_mist_dirty = true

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
	_flocks.clear()
	if _birds_ci != null:
		_birds_ci.queue_redraw()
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
		if wind_strength > 0.0:
			a.position += wind_vec() * delta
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
	if _birds_ci != null:
		_birds_step(delta)
		_smoke_ci.visible = layer_on.smoke and not _embers.is_empty()
		if _smoke_ci.visible:
			_smoke_ci.queue_redraw()
		_mist_step()

## Biome weather: keep up to WX_CAP particles inside the visible rect (wrapped into it, so they stay world-anchored
## while the camera moves) and draw them in one pass. Count = density x visible area, so zooming out stays capped.
func _weather(delta: float) -> void:
	var kind := ""
	if view_biome > 0 and view_biome < Biomes.STORM.size():
		kind = Biomes.STORM[view_biome]
	if not WX.has(kind) or (live_weather and kind in REAL_WX):   # live weather falls when it is really there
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

# --- lane look-lk6: the living layers ----------------------------------------------------------------------------

func _layer_item(z: int, cb: Callable) -> Node2D:
	var n := Node2D.new()
	n.z_index = z
	n.visible = false
	n.draw.connect(cb)
	add_child(n)
	return n

## The visible rect in this node's local px (as _weather), or an empty rect with no viewport.
func _view_rect() -> Rect2:
	var vp := get_viewport()
	if vp == null:
		return Rect2()
	return (get_global_transform().affine_inverse() * get_canvas_transform().affine_inverse()) * Rect2(Vector2.ZERO, vp.get_visible_rect().size)

## What the layers draw now (the bench prints it; tests check the caps).
func stats() -> Dictionary:
	var nb := 0
	for fl in _flocks:
		nb += int(fl[2])
	return {"flocks": _flocks.size(), "birds": nb, "flocks_spawned": flocks_spawned,
		"smoke_cols": mini(_embers.size(), SMOKE_COLS) if layer_on.smoke else 0, "smoke_puffs": smoke_items().size(),
		"mist_amount": snappedf(mist_amount, 0.01), "mist_banks": mist_items().size()}

## The visible rect in this node's local px (colony_view: which cells to offer the mist).
func view_rect() -> Rect2:
	return _view_rect()

# --- birds -------------------------------------------------------------------------------------------------------

static func bird_atlas() -> ImageTexture:
	if _bird_tex == null:
		var cw := int(BIRD_CELL.x)
		var ch := int(BIRD_CELL.y)
		var im := Px.img(cw * 6, ch)
		for sh in 2:
			for f in 3:
				var rows: Array = BIRD[f]
				var cell := Px.img(cw, ch)
				for y in rows.size():
					var row: String = rows[y]
					for x in row.length():
						if row[x] == "X":
							cell.set_pixel(x + 1, y + 1, P.SHADOW if sh == 1 else P.WOOL[2])
				if sh == 0:
					Px.edge_light(cell, P.WHITE, P.WOOL[0])
					Px.outline(cell, P.INK)
				im.blit_rect(cell, Rect2i(0, 0, cw, ch), Vector2i((f + 3 * sh) * cw, 0))
		_bird_tex = ImageTexture.create_from_image(im)
	return _bird_tex

## Start a flock just outside one edge of the view (its shadow too), heading across it. False when birds are off,
## it is night or storm, heavy weather grounds them, FLOCKS_MAX are up, or there is no view.
func spawn_flock() -> bool:
	if not layer_on.birds or night or weather in BIRD_GROUNDED or _flocks.size() >= FLOCKS_MAX:
		return false
	var r := _view_rect()
	if r.size.x < 2.0 or r.size.y < 2.0:
		return false
	var dir := Vector2.from_angle(_brng.randf_range(-0.45, 0.45))
	if _brng.randf() < 0.5:
		dir = -dir
	var side := Vector2(-dir.y, dir.x)
	var reach := absf(dir.x) * r.size.x * 0.5 + absf(dir.y) * r.size.y * 0.5 + 60.0
	var head := r.get_center() - dir * reach + side * _brng.randf_range(-0.35, 0.35) * r.size.y - BIRD_SHADOW * 0.5
	_flocks.append([head, dir, _brng.randi_range(FLOCK_BIRDS.x, FLOCK_BIRDS.y), _brng.randf() * 10.0, _brng.randf_range(0.8, 1.2)])
	flocks_spawned += 1
	return true

## Bench helper: keep one flock crossing the view (a no-op when birds cannot fly now).
func bench_flock() -> void:
	if _flocks.is_empty():
		spawn_flock()

func _birds_step(delta: float) -> void:
	if not layer_on.birds or night:
		if not _flocks.is_empty():
			_flocks.clear()            # night or a storm: the birds are gone (none in the air when it lifts)
		_birds_ci.visible = false
		return
	_bird_t -= delta
	if _bird_t <= 0.0:
		_bird_t = _brng.randf_range(BIRD_EVERY.x, BIRD_EVERY.y)
		spawn_flock()
	if _flocks.is_empty():
		_birds_ci.visible = false
		return
	var r := _view_rect().grow(160.0)
	for i in range(_flocks.size() - 1, -1, -1):
		var fl: Array = _flocks[i]
		fl[0] = (fl[0] as Vector2) + (fl[1] as Vector2) * (BIRD_SPEED * delta)
		if r.size.x > 0.0 and not r.has_point(fl[0]) and ((fl[0] as Vector2) - r.get_center()).dot(fl[1]) > 0.0:
			_flocks.remove_at(i)       # past the far edge: gone
	_birds_ci.visible = not _flocks.is_empty()
	_birds_ci.queue_redraw()

## Every bird as [dst Rect2, src Rect2]: the ground shadows first (offset by height, no bob), then the birds
## (title V: rank r birds 14 px back and 11 px out; flap in bursts, then glide).
func bird_items() -> Array:
	var out: Array = []
	for pass_i in 2:
		for fl in _flocks:
			var head: Vector2 = fl[0]
			var dir: Vector2 = fl[1]
			var side := Vector2(-dir.y, dir.x)
			for i in int(fl[2]):
				var rank := (i + 1) / 2
				var sgn := -1.0 if i % 2 == 1 else 1.0
				var ts: float = _t + float(fl[3]) + i * 0.37
				var p := head - dir * 14.0 * rank + side * 11.0 * rank * sgn
				var fr := 1
				if fmod(ts, 3.2) < 1.9:
					fr = [0, 1, 2, 1][int(ts * 9.0) % 4]
				if pass_i == 0:
					p += BIRD_SHADOW * float(fl[4])
					fr += 3
				else:
					p.y += sin((ts + i * 0.7) * 2.3) * 2.0
				out.append([Rect2((p - BIRD_CELL * 0.5).round(), BIRD_CELL), Rect2(fr * BIRD_CELL.x, 0, BIRD_CELL.x, BIRD_CELL.y)])
	return out

func _draw_birds() -> void:
	if _flocks.is_empty():
		return
	var tex := bird_atlas()
	for it in bird_items():
		_birds_ci.draw_texture_rect_region(tex, it[0], it[1])

# --- smoke -------------------------------------------------------------------------------------------------------

static func smoke_atlas() -> ImageTexture:
	if _smoke_tex == null:
		var w := 0
		for r: int in SMOKE_R:
			w += r * 2 + 4
		var im := Px.img(w, int(SMOKE_R[SMOKE_R.size() - 1]) * 2 + 4)
		var x := 0
		_smoke_src.clear()
		for r: int in SMOKE_R:
			var sz := r * 2 + 4
			var cell := Px.img(sz, sz)
			Px.shaded_ellipse(cell, sz / 2.0, sz / 2.0, r, r * 0.9, P.SMOKE, 0, 3, true)
			Px.outline(cell, P.INK_SOFT)
			im.blit_rect(cell, Rect2i(0, 0, sz, sz), Vector2i(x, 0))
			_smoke_src.append(Rect2(x, 0, sz, sz))
			x += sz
		_smoke_tex = ImageTexture.create_from_image(im)
	return _smoke_tex

## Every puff as [dst Rect2, src Rect2, alpha]: SMOKE_PUFFS per ember source (the first SMOKE_COLS), each rising
## SMOKE_RISE px over SMOKE_CYCLE s from SMOKE_BASE px above the ember source (clear of the flame, so the fire and
## its sparks stay bright), growing, meandering wider with height, leaning with the wind (more the higher it is),
## alpha in over SMOKE_FADE_IN of the rise and out with height (the title's curve).
func smoke_items() -> Array:
	var out: Array = []
	if not layer_on.smoke or _embers.is_empty():
		return out
	smoke_atlas()
	var lean := _smoke_lean()
	var nr := SMOKE_R.size()
	for k in mini(_embers.size(), SMOKE_COLS):
		var src: Vector2 = _embers[k]
		var ph := Px.rand01(int(src.x), int(src.y), 4021)        # a fixed phase per fire spot
		var base := src + Vector2(0, -SMOKE_BASE)
		for i in SMOKE_PUFFS:
			var a := fposmod(_t / SMOKE_CYCLE + float(i) / SMOKE_PUFFS + ph, 1.0)
			var al := smoothstep(0.0, SMOKE_FADE_IN, a) * pow(1.0 - a, 1.3) * SMOKE_ALPHA
			if al < 0.02:
				continue
			var sr: Rect2 = _smoke_src[mini(int(a * nr), nr - 1)]
			var p := base + Vector2(sin(a * 7.0 + i * 1.3 + ph * TAU) * 2.5 * a, -a * SMOKE_RISE) + lean * (a * a)
			out.append([Rect2((p - sr.size * 0.5).round(), sr.size), sr, al])
	return out

## How far the top of a column leans (px): calm = straight up; it bends over more the higher it is (x a^2).
func _smoke_lean() -> Vector2:
	return wind_vec() * (SMOKE_CYCLE * 0.6)

func _draw_smoke() -> void:
	var tex := smoke_atlas()
	for it in smoke_items():
		_smoke_ci.draw_texture_rect_region(tex, it[0], it[1], Color(1, 1, 1, it[2]))

# --- dawn mist ---------------------------------------------------------------------------------------------------

## The mist the clock asks for at a day fraction (0 = sunrise): in over MIST_IN, full through dawn, out over MIST_OUT.
static func mist_for_time(f: float) -> float:
	f = fposmod(f, 1.0)
	if f >= MIST_IN[0]:
		return smoothstep(MIST_IN[0], MIST_IN[1], f)
	if f < MIST_OUT[0]:
		return 1.0
	if f >= MIST_OUT[1]:
		return 0.0
	return 1.0 - smoothstep(MIST_OUT[0], MIST_OUT[1], f)

## What mist_auto sets: the clock's mist, none in a storm or with the layer off.
func mist_target() -> float:
	return 0.0 if (storm or not layer_on.mist) else mist_for_time(day_frac)

## A source cell in view (colony_view, 2x/s while mist_target() > 0): `local` = its centre in this node's px, `cell`
## its world cell (the bank's place, shape and life hash from it, so a cell always gets the same bank).
func add_mist_cell(local: Vector2, cell: Vector2i, kind: int) -> void:
	if kind <= MistKind.NONE or kind >= MIST_DENSITY.size() or Px.rand01(cell.x, cell.y, 5113) >= MIST_DENSITY[kind]:
		return
	_mist_cells.append([local, cell, kind])
	_mist_dirty = true

func _mist_step() -> void:
	if mist_auto:
		mist_amount = mist_target()
	mist_amount = clampf(mist_amount, 0.0, 1.0)
	if _mist_dirty:
		_mist_dirty = false
		_mist_banks.clear()
		for mc in _mist_cells:
			var cell: Vector2i = mc[1]
			var base: Vector2 = mc[0] + Vector2(Px.rand01(cell.x, cell.y, 5115) * 56.0 - 28.0, Px.rand01(cell.x, cell.y, 5116) * 40.0 - 20.0)
			# rand01 runs up to 1.0 itself (1 cell in 65,536): the last bank, never one past it.
			_mist_banks.append([base.round(), mini(int(Px.rand01(cell.x, cell.y, 5117) * MIST_SIZES.size()), MIST_SIZES.size() - 1), Px.rand01(cell.x, cell.y, 5114), Px.rand01(cell.x, cell.y, 5118) * TAU])
		if _mist_banks.size() > MIST_CAP:
			_mist_banks.sort_custom(func(a, b): return a[2] < b[2])
			_mist_banks.resize(MIST_CAP)
	_mist_ci.visible = layer_on.mist and mist_amount > 0.0 and not _mist_banks.is_empty()
	if _mist_ci.visible:
		_mist_ci.queue_redraw()

static func mist_atlas() -> ImageTexture:
	if _mist_tex == null:
		var w := 0
		var h := 0
		for sz: Vector2i in MIST_SIZES:
			w += sz.x + 1
			h = maxi(h, sz.y)
		var im := Px.img(w, h)
		var x := 0
		_mist_src.clear()
		for v in MIST_SIZES.size():
			var sz: Vector2i = MIST_SIZES[v]
			im.blit_rect(_mist_bank(sz.x, sz.y, 7301 + v * 17), Rect2i(0, 0, sz.x, sz.y), Vector2i(x, 0))
			_mist_src.append(Rect2(x, 0, sz.x, sz.y))
			x += sz.x + 1
		_mist_tex = ImageTexture.create_from_image(im)
	return _mist_tex

## One low bank: 2-3 soft lobes with thin waists, three stepped alpha tiers with hard pixel edges (no outline: it is
## air), lit cream along the top-left rim, the WOOL shade along the bottom edge (light from the top left).
static func _mist_bank(w: int, h: int, sd: int) -> Image:
	var c := Px.img(w, h)
	var tiers := [0.12, 0.2, 0.28]
	var n := 3 if w >= 96 else 2
	var lobes: Array = []
	for i in n:
		lobes.append([(i + 0.5) / n + (Px.rand01(sd, i, 1) - 0.5) * 0.12, 0.5 / n + 0.06 + Px.rand01(sd, i, 2) * 0.05, 0.42 + Px.rand01(sd, i, 3) * 0.22])
	for x in w:
		var u := (x + 0.5) / w
		var best := 0.0
		var cy := 0.0
		for lb: Array in lobes:
			var d := (u - float(lb[0])) / float(lb[1])
			if 1.0 - d * d > best:
				best = 1.0 - d * d
				cy = float(lb[2]) * (h - 1)
		if best <= 0.0:
			continue
		var lump := Px.noise(x, 0, sd, 7.0) * 0.6 + Px.noise(x, 3, sd + 1, 3.0) * 0.4
		var half := sqrt(best) * h * 0.5 * (0.65 + 0.35 * lump)
		var top := maxi(roundi(cy - half * 0.85), 0)
		var bot := mini(roundi(cy + half * 0.55), h - 1)
		for y in range(top, bot + 1):
			var k := 2 if (y - top >= 3 and bot - y >= 2 and best > 0.45) else (1 if (y - top >= 1 and bot - y >= 1) else 0)
			var tone: Color = P.MIST[1]
			if y - top <= 1 and u < 0.7:
				tone = P.MIST[2]                  # lit rim, top-left
			elif bot - y == 0:
				tone = P.MIST[0]                  # shaded underside
			c.set_pixel(x, y, Color(tone.r, tone.g, tone.b, tiers[k]))
	return c

## Every bank as [dst Rect2, src Rect2, alpha]: each fades with mist_amount, the shorter-lived ones (high h) first,
## so the mist thins out bank by bank as the morning goes on; all drift slowly side to side.
func mist_items() -> Array:
	var out: Array = []
	if not layer_on.mist or mist_amount <= 0.0:
		return out
	mist_atlas()
	var drift := _mist_drift()
	for b in _mist_banks:
		var al := clampf((mist_amount - float(b[2]) * 0.7) / 0.3, 0.0, 1.0)
		if al <= 0.02:
			continue
		var sr: Rect2 = _mist_src[b[1]]
		var ph: float = b[3]
		var p: Vector2 = b[0] + Vector2(sin(_t * 0.06 + ph) * 12.0, sin(_t * 0.045 + ph * 1.7) * 2.0) + drift
		out.append([Rect2((p - sr.size * 0.5).round(), sr.size), sr, al])
	return out

## How far the banks sit downwind (px): calm = none.
func _mist_drift() -> Vector2:
	return (wind_vec() * 0.5).round()

## Lane look-lk6-mist (Owen 12-19, "Roofs poke through"): mist lies on the ground. colony_view.attach moves the mist's
## canvas item into the world, just under the y-sorted root: over the terrain, the water and the ground shadows, under
## the trees, buildings, cranes and units, so tall things rise out of the banks. Smoke and birds stay in this node.
## The item keeps drawing in this node's px (mist_xform) and is freed with this node.
func mist_under(ysort: Node2D) -> void:
	var p := ysort.get_parent()
	if p == null or _mist_ci == null:
		return
	_mist_ci.get_parent().remove_child(_mist_ci)
	_mist_ci.name = "AmbientMist"
	p.add_child(_mist_ci)
	p.move_child(_mist_ci, ysort.get_index())

## This node's px -> the mist item's px (identity while the item is still this node's child).
func mist_xform() -> Transform2D:
	return _mist_ci.get_global_transform().affine_inverse() * get_global_transform()

func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE and is_instance_valid(_mist_ci) and _mist_ci.get_parent() != self:
		_mist_ci.queue_free()

func _draw_mist() -> void:
	var tex := mist_atlas()
	_mist_ci.draw_set_transform_matrix(mist_xform())
	for it in mist_items():
		_mist_ci.draw_texture_rect_region(tex, it[0], it[1], Color(1, 1, 1, it[2]))

# --- wind --------------------------------------------------------------------------------------------------------

## The wind hook: blowing toward `dir` (any length; zero = calm) at `strength` 0..1.
func set_wind(dir: Vector2, strength: float) -> void:
	wind_dir = dir.normalized() if dir != Vector2.ZERO else Vector2.RIGHT
	wind_strength = clampf(strength, 0.0, 1.0) if dir != Vector2.ZERO else 0.0

## The wind as a velocity (px/s); zero when calm.
func wind_vec() -> Vector2:
	return wind_dir * (wind_strength * WIND_PX)
