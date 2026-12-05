extends Node
## Wires input -> commands -> sim (fixed tick) -> interpolated rendering.
## The only place that reads Input. Holds no game state of its own beyond view state.

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const SimClock = preload("res://sim/sim_clock.gd")
const Commands = preload("res://sim/commands.gd")
const SaveSystem = preload("res://sim/save_system.gd")
const Settings = preload("res://ui/settings.gd")
const Hud = preload("res://ui/hud.gd")
const ChunkRenderer = preload("res://game/chunk_renderer.gd")
const TileArt = preload("res://game/tile_art.gd")
const Bench = preload("res://game/bench.gd")

const ZOOM_MIN := 1          # zoom-out cap (1 screen px per art px)
const ZOOM_MAX := 6
const ORIGIN_SHIFT_PX := 8192.0
const SUB_PER_PX := Defs.SUB / Defs.TILE_PX

var sim
var clock
var settings
var hud
var chunks
var hero_sprite: Sprite2D
var camera: Camera2D
var zoom := 3

var move_override = null     # Vector2i set by the bench instead of the keyboard
var _sent_move := Vector2i.ZERO
var _seen_x := 0             # last wrapped hero x we saw (SUB)
var _ux := 0                 # unwrapped hero x (SUB): keeps counting past the seam
var _frame_ms := 0.0
var _worst_frame_ms := 0.0
var _hud_timer := 0.0
var render_px := Vector2.ZERO   # last drawn hero position in unwrapped world px (debug/bench)
var laps := 0
var quick_path: String = SaveSystem.QUICK_PATH   # tests point this elsewhere

func _ready() -> void:
	settings = Settings.new()
	settings.load_cfg()
	settings.apply()
	var bench_on := _arg("bench") != ""
	var seed := _arg("seed").to_int() if _arg("seed") != "" else _random_seed()
	seed = seed & 0x7fffffff
	sim = Sim.new()
	sim.new_game(seed, Defs.WORLD_W - 40 if bench_on else -1)
	clock = SimClock.new(sim)

	var world_root := Node2D.new()
	add_child(world_root)
	chunks = ChunkRenderer.new()
	world_root.add_child(chunks)
	chunks.setup(sim.world)
	hero_sprite = Sprite2D.new()
	hero_sprite.texture = TileArt.build_hero()
	hero_sprite.offset = Vector2(0, -3)
	world_root.add_child(hero_sprite)
	camera = Camera2D.new()
	world_root.add_child(camera)
	camera.make_current()
	_set_zoom(zoom)

	hud = Hud.new()
	hud.settings = settings
	add_child(hud)
	_reset_view()
	print("Project Colony: seed %d, hero tile %s" % [sim.seed, sim.hero_tile()])
	if bench_on:
		var b = Bench.new()
		b.main = self
		b.seconds = maxf(10.0, _arg("bench").to_float()) if _arg("bench") != "1" else 40.0
		b.shot = _arg("shot") != ""
		add_child(b)

static func _arg(name: String) -> String:
	for a in OS.get_cmdline_args() + OS.get_cmdline_user_args():
		if a == "--" + name:
			return "1"
		if a.begins_with("--" + name + "="):
			return a.substr(name.length() + 3)
	return ""

static func _random_seed() -> int:
	var r := RandomNumberGenerator.new()
	r.randomize()
	return r.randi() & 0x7fffffff

func _reset_view() -> void:
	_seen_x = sim.hero_x
	_ux = sim.hero_x
	laps = 0
	chunks.clear()
	chunks.set_origin(snappedf(sim.hero_x / float(SUB_PER_PX), 512.0), snappedf(sim.hero_y / float(SUB_PER_PX), 512.0))
	_sent_move = Vector2i.ZERO

func _set_zoom(z: int) -> void:
	zoom = clampi(z, ZOOM_MIN, ZOOM_MAX)
	camera.zoom = Vector2(zoom, zoom)

# --- Frame ----------------------------------------------------------------------

func _process(delta: float) -> void:
	_frame_ms = delta * 1000.0
	_worst_frame_ms = maxf(_worst_frame_ms, _frame_ms)
	_send_move_intent()
	var alpha: float = clock.advance(delta)

	# Track an unwrapped x so the camera glides across the seam instead of jumping W tiles.
	var d := Defs.wrap_delta_sub(sim.hero_x, _seen_x)
	_ux += d
	_seen_x = sim.hero_x
	laps = floori(float(_ux) / Defs.WORLD_W_SUB)
	var rx := float(_ux) - float(Defs.wrap_delta_sub(sim.hero_x, sim.prev_x)) * (1.0 - alpha)
	var ry := lerpf(float(sim.prev_y), float(sim.hero_y), alpha)
	render_px = Vector2(rx / SUB_PER_PX, ry / SUB_PER_PX)   # (float32 only for the debug copy)
	var px := rx / SUB_PER_PX
	var py := ry / SUB_PER_PX

	# Floating origin: keep node coordinates small (float32) however far the hero walks.
	if absf(px - chunks.origin_x) > ORIGIN_SHIFT_PX or absf(py - chunks.origin_y) > ORIGIN_SHIFT_PX:
		chunks.set_origin(snappedf(px, 512.0), snappedf(py, 512.0))
	var local := Vector2(px - chunks.origin_x, py - chunks.origin_y)
	hero_sprite.position = local
	camera.position = local
	var vp := get_viewport().get_visible_rect().size / float(zoom)
	chunks.update_view(px, py, vp)

	_hud_timer -= delta
	if _hud_timer <= 0.0:
		_hud_timer = 0.25
		_update_hud()

func _send_move_intent() -> void:
	var m: Vector2i
	if move_override != null:
		m = move_override
	elif hud.panel.visible:
		m = Vector2i.ZERO
	else:
		m.x = int(_key(KEY_D) or _key(KEY_RIGHT)) - int(_key(KEY_A) or _key(KEY_LEFT))
		m.y = int(_key(KEY_S) or _key(KEY_DOWN)) - int(_key(KEY_W) or _key(KEY_UP))
	if m != _sent_move:
		_sent_move = m
		sim.enqueue(Commands.move(sim.tick, m.x, m.y))

static func _key(k: Key) -> bool:
	return Input.is_physical_key_pressed(k)

func _unhandled_input(e: InputEvent) -> void:
	if e is InputEventKey and e.pressed and not e.echo:
		match e.physical_keycode:
			KEY_ESCAPE: hud.toggle_panel()
			KEY_SPACE: sim.enqueue(Commands.set_paused(sim.tick, not _pause_target()))
			KEY_1: sim.enqueue(Commands.set_speed(sim.tick, 1))
			KEY_2: sim.enqueue(Commands.set_speed(sim.tick, 2))
			KEY_3: sim.enqueue(Commands.set_speed(sim.tick, 3))
			KEY_F3: hud.debug_label.visible = not hud.debug_label.visible
			KEY_F5: quick_save()
			KEY_F9: quick_load()
			_: return
		get_viewport().set_input_as_handled()
	elif e is InputEventMouseButton and e.pressed:
		if e.button_index == MOUSE_BUTTON_WHEEL_UP:
			_set_zoom(zoom + 1)
		elif e.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			_set_zoom(zoom - 1)

## Pause state after any still-queued pause commands land (so double-taps toggle correctly).
func _pause_target() -> bool:
	var p: bool = sim.paused
	for c in sim._queue:
		if c.get("type") == "pause":
			p = c.get("on")
	return p

func quick_save() -> void:
	var err := SaveSystem.save_file(quick_path, sim, Settings.VERSION)
	hud.toast("Saved" if err == "" else "Save failed: " + err)

func quick_load() -> void:
	var s = Sim.new()
	var err := SaveSystem.load_file(quick_path, s)
	if err != "":
		hud.toast("Load failed: " + err)
		return
	sim = s
	clock.sim = s
	clock.reset()
	chunks.setup(sim.world)
	_reset_view()
	hud.toast("Loaded")

func _update_hud() -> void:
	hud.set_status("PAUSED" if sim.paused else "%dx" % sim.speed)
	if not hud.debug_label.visible:
		_worst_frame_ms = 0.0
		return
	var t: Vector2i = sim.hero_tile()
	hud.debug_label.text = "\n".join([
		"FPS %d   frame %.2f ms (worst %.1f)" % [Engine.get_frames_per_second(), _frame_ms, _worst_frame_ms],
		"Sim %d ticks/s (target %d at %dx)%s   tick %d" % [clock.ticks_last_second, Defs.TICK_RATE * sim.speed, sim.speed, "  PAUSED" if sim.paused else "", sim.tick],
		"Hero tile %d, %d   lap %d   %s" % [t.x, t.y, laps, Defs.TERRAIN_NAMES[sim.world.tile(t.x, t.y)]],
		"Chunks %d drawn, %d cached   worst build %.2f ms" % [chunks.loaded_count(), sim.world.cached_count(), chunks.worst_build_ms],
		"Seed %d   zoom %dx   %s" % [sim.seed, zoom, renderer_name()],
	])
	_worst_frame_ms = 0.0

static func renderer_name() -> String:
	return RenderingServer.get_current_rendering_method() + " / " + RenderingServer.get_video_adapter_name()
