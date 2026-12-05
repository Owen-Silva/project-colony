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
const World = preload("res://sim/world.gd")
const ColonyView = preload("res://game/colony_view.gd")
const ColonyHud = preload("res://ui/colony_hud.gd")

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

# Colony view state (client-side only; every change to the colony goes through commands).
var colony_view
var hud_colony
var build_kind := ""          # building being placed ("" = not in build mode)
var ghost_tile := Vector2i.ZERO
var selected_id := 0
var _sent_gather := -1
var _sent_gather_tick := -10
var _mouse_gather := false

func _ready() -> void:
	settings = Settings.new()
	settings.load_cfg()
	settings.apply()
	var bench_on := _arg("bench") != ""
	var seed := _arg("seed").to_int() if _arg("seed") != "" else _random_seed()
	seed = seed & 0x7fffffff
	sim = Sim.new()
	if bench_on:
		sim.new_game(seed, Defs.WORLD_W - 3, Sim.seam_row(World.new(seed), 12, 16))   # colony on the seam
	else:
		sim.new_game(seed)
	clock = SimClock.new(sim)

	var world_root := Node2D.new()
	add_child(world_root)
	chunks = ChunkRenderer.new()
	world_root.add_child(chunks)
	chunks.setup(sim.world)
	colony_view = ColonyView.new()
	colony_view.sim = sim
	world_root.add_child(colony_view)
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
	hud_colony = ColonyHud.new()
	add_child(hud_colony)
	hud_colony.build_chosen.connect(begin_build)
	hud_colony.workers_delta.connect(_on_workers_delta)
	hud_colony.cancel_pressed.connect(request_cancel_selected)
	hud_colony.close_pressed.connect(deselect)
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
	colony_view.sim = sim
	colony_view.origin = Vector2(chunks.origin_x, chunks.origin_y)
	colony_view.cam_ux = px
	colony_view.alpha = alpha
	_update_ghost()
	_update_gather()
	colony_view.queue_redraw()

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
			KEY_ESCAPE:
				if build_kind != "":
					end_build()
				elif selected_id != 0:
					deselect()
				else:
					hud.toggle_panel()
			KEY_SPACE: sim.enqueue(Commands.set_paused(sim.tick, not _pause_target()))
			KEY_1: sim.enqueue(Commands.set_speed(sim.tick, 1))
			KEY_2: sim.enqueue(Commands.set_speed(sim.tick, 2))
			KEY_3: sim.enqueue(Commands.set_speed(sim.tick, 3))
			KEY_F3: hud.debug_label.visible = not hud.debug_label.visible
			KEY_B:
				end_build()
				hud_colony.toggle_build_bar()
			KEY_F5: quick_save()
			KEY_F9: quick_load()
			_: return
		get_viewport().set_input_as_handled()
	elif e is InputEventMouseButton and e.pressed:
		if e.button_index == MOUSE_BUTTON_WHEEL_UP:
			_set_zoom(zoom + 1)
		elif e.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			_set_zoom(zoom - 1)
		elif e.button_index == MOUSE_BUTTON_LEFT:
			_on_left_click(e.position)
		elif e.button_index == MOUSE_BUTTON_RIGHT:
			if build_kind != "":
				end_build()
			else:
				deselect()
	elif e is InputEventMouseButton and not e.pressed and e.button_index == MOUSE_BUTTON_LEFT:
		_mouse_gather = false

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
	end_build()
	deselect()
	hud.toast("Loaded")

func _update_hud() -> void:
	hud.set_status("PAUSED" if sim.paused else "%dx" % sim.speed)
	hud_colony.refresh(sim, selected_id)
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

# --- Mouse picking (floating origin + wrap) -------------------------------------------

func screen_center() -> Vector2:
	return get_viewport().get_visible_rect().size * 0.5

## Unwrapped world px under a screen point, as 64-bit floats (x, y).
func screen_to_world(sp: Vector2) -> Array:
	var c := screen_center()
	var ox: float = chunks.origin_x
	var oy: float = chunks.origin_y
	var lx: float = camera.position.x + (sp.x - c.x) / float(zoom)
	var ly: float = camera.position.y + (sp.y - c.y) / float(zoom)
	return [lx + ox, ly + oy]

## Tile under a screen point (x wrapped into [0, WORLD_W)).
func screen_to_tile(sp: Vector2) -> Vector2i:
	var w := screen_to_world(sp)
	return Vector2i(posmod(floori(w[0] / Defs.TILE_PX), Defs.WORLD_W), floori(w[1] / Defs.TILE_PX))

## Screen point of a tile's centre (the copy of the tile nearest the camera).
func tile_to_screen(t: Vector2i) -> Vector2:
	var wpx := float(Defs.WORLD_W * Defs.TILE_PX)
	var ox: float = chunks.origin_x
	var oy: float = chunks.origin_y
	var cam_ux: float = camera.position.x + ox
	var wx := (t.x + 0.5) * Defs.TILE_PX
	var d := fposmod(wx - fposmod(cam_ux, wpx) + wpx * 0.5, wpx) - wpx * 0.5
	var lx: float = cam_ux + d - ox
	var ly: float = (t.y + 0.5) * Defs.TILE_PX - oy
	return Vector2((lx - camera.position.x) * zoom, (ly - camera.position.y) * zoom) + screen_center()

func _mouse_over_ui() -> bool:
	return get_viewport().gui_get_hovered_control() != null

# --- Build mode, selection, gathering --------------------------------------------------

func begin_build(kind: String) -> void:
	build_kind = kind
	deselect()

func end_build() -> void:
	build_kind = ""
	colony_view.ghost_kind = ""
	hud_colony.set_tip("", Vector2.ZERO, true)

func try_place() -> void:
	if build_kind == "":
		return
	var err: String = sim.placement_error(build_kind, ghost_tile.x, ghost_tile.y)
	if err != "":
		hud.toast("Can't build here: " + err)
		return
	sim.enqueue(Commands.place(sim.tick, build_kind, ghost_tile.x, ghost_tile.y))
	if not Input.is_key_pressed(KEY_SHIFT):   # Shift-click keeps placing
		end_build()

func _update_ghost() -> void:
	if build_kind == "":
		return
	var size: Vector2i = Defs.BUILDINGS[build_kind].size
	var mp := get_viewport().get_mouse_position()
	var w := screen_to_world(mp)
	# Footprint centred on the cursor.
	ghost_tile = Vector2i(posmod(floori(w[0] / Defs.TILE_PX - (size.x - 1) * 0.5), Defs.WORLD_W),
		floori(w[1] / Defs.TILE_PX - (size.y - 1) * 0.5))
	var err: String = sim.placement_error(build_kind, ghost_tile.x, ghost_tile.y)
	colony_view.ghost_kind = build_kind
	colony_view.ghost_tile = ghost_tile
	colony_view.ghost_ok = err == ""
	var text := "%s: %s" % [Defs.BUILDINGS[build_kind].name, ColonyHud.cost_text(Defs.BUILDINGS[build_kind].cost)]
	if err != "":
		text += "\n" + err
	hud_colony.set_tip(text, mp, err == "")

func select_building(id: int) -> void:
	selected_id = id
	colony_view.selected_id = id
	hud_colony.show_building(sim, id)

func deselect() -> void:
	selected_id = 0
	colony_view.selected_id = 0
	hud_colony.panel.visible = false

func request_cancel_selected() -> void:
	if selected_id != 0:
		sim.enqueue(Commands.cancel(sim.tick, selected_id))
		deselect()

func _on_workers_delta(d: int) -> void:
	var b = sim.colony.building(selected_id)
	if b == null:
		return
	var n: int = b.workers
	for c in sim._queue:      # stack rapid clicks on top of still-queued changes
		if c.get("type") == "workers" and int(c.get("id")) == selected_id:
			n = int(c.get("n"))
	sim.enqueue(Commands.set_workers(sim.tick, selected_id, n + d))

func _on_left_click(sp: Vector2) -> void:
	if build_kind != "":
		try_place()
		return
	var t := screen_to_tile(sp)
	var bid = sim.world.blocked.get(Defs.tkey(t.x, t.y))
	if bid != null:
		select_building(bid)
	elif sim.can_hero_gather(t):
		_mouse_gather = true
	else:
		deselect()

## Hold E (nearest thing in reach, the one under the mouse first) or hold the mouse on it.
func _update_gather() -> void:
	var want := -1
	if build_kind == "" and not hud.panel.visible and move_override == null:
		var mt := screen_to_tile(get_viewport().get_mouse_position())
		if _mouse_gather and Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT):
			if sim.can_hero_gather(mt):
				want = Defs.tkey(mt.x, mt.y)
		else:
			_mouse_gather = false
		if want < 0 and _key(KEY_E):
			want = _nearest_gatherable(mt)
	var stale: bool = want >= 0 and sim.hero_gather != want and sim.tick > _sent_gather_tick + 1
	if want != _sent_gather or stale:
		_sent_gather = want
		_sent_gather_tick = sim.tick
		var p := Defs.key_tile(want) if want >= 0 else Vector2i(-1, 0)
		sim.enqueue(Commands.gather(sim.tick, p.x, p.y))

func _nearest_gatherable(mouse_tile: Vector2i) -> int:
	if sim.can_hero_gather(mouse_tile):
		return Defs.tkey(mouse_tile.x, mouse_tile.y)
	var h: Vector2i = sim.hero_tile()
	for off in [Vector2i(0, 0), Vector2i(_sent_move.x, _sent_move.y), Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1),
			Vector2i(1, 1), Vector2i(-1, 1), Vector2i(1, -1), Vector2i(-1, -1)]:
		var t := Vector2i(posmod(h.x + off.x, Defs.WORLD_W), h.y + off.y)
		if sim.can_hero_gather(t):
			return Defs.tkey(t.x, t.y)
	return -1
