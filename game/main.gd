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
const NightOverlay = preload("res://game/night_overlay.gd")
const MapView = preload("res://game/map_view.gd")
const SurvivalHud = preload("res://ui/survival_hud.gd")
const TitleMenu = preload("res://ui/title_menu.gd")

const ZOOM_MIN := 1          # zoom-out cap (1 screen px per art px)
const ZOOM_MAX := 6
const ORIGIN_SHIFT_PX := 8192.0
const SUB_PER_PX := Defs.SUB / Defs.TILE_PX
const AUTOSAVE_SECONDS := 180.0   # real seconds between autosaves (and one on quit)
const AUTOSAVE_SLOTS := 3         # rotating: auto_0..auto_2, the oldest is overwritten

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

# Stage 1B view state.
var show_title := true        # false: straight into a game (tests, --bench, --no-title)
var playing := false          # a real game is running (not the title backdrop)
var bench_on := false
var world_root: Node2D
var night                     # game/night_overlay.gd
var map_layer: CanvasLayer
var map_view                  # game/map_view.gd
var hud_survival              # ui/survival_hud.gd
var title                     # ui/title_menu.gd
var save_dir := "user://saves/"
var _autosave_t := 0.0
var _sent_attack := [false, 0]
var _attack_click_id := 0     # creature clicked with the left button (held = keep swinging)
var _map_press := Vector2.ZERO
var _map_pressing := false
var _map_dragging := false

func _ready() -> void:
	settings = Settings.new()
	settings.load_cfg()
	settings.apply()
	bench_on = _arg("bench") != ""
	if bench_on or _arg("no-title") != "":
		show_title = false
	var seed := _arg("seed").to_int() if _arg("seed") != "" else _random_seed()
	seed = seed & 0x7fffffff
	sim = Sim.new()
	if bench_on:
		sim.new_game(seed, Defs.WORLD_W - 3, Sim.seam_row(World.new(seed), 12, 16))   # colony on the seam
	else:
		sim.new_game(seed)
	clock = SimClock.new(sim)

	world_root = Node2D.new()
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
	night = NightOverlay.new()
	add_child(night)
	night.setup(world_root, "2d" if _arg("lights") == "2d" else "mask")
	map_layer = CanvasLayer.new()
	map_layer.layer = 3
	add_child(map_layer)
	map_view = MapView.new()
	map_layer.add_child(map_view)
	map_view.visible = false
	map_view.reset(sim)

	hud = Hud.new()
	hud.settings = settings
	add_child(hud)
	hud_colony = ColonyHud.new()
	add_child(hud_colony)
	hud_colony.build_chosen.connect(begin_build)
	hud_colony.workers_delta.connect(_on_workers_delta)
	hud_colony.cancel_pressed.connect(request_cancel_selected)
	hud_colony.close_pressed.connect(deselect)
	hud_survival = SurvivalHud.new()
	add_child(hud_survival)
	hud_survival.load_last_pressed.connect(load_latest)
	hud_survival.title_pressed.connect(quit_to_title)
	hud.quit_to_title.connect(quit_to_title)
	title = TitleMenu.new()
	title.saves_fn = save_entries
	title.seed_hint = _arg("seed")
	add_child(title)
	title.new_game.connect(start_new_game)
	title.load_path.connect(load_game)
	title.quit_pressed.connect(func(): get_tree().quit())
	_reset_view()
	if show_title:
		title.open()
		playing = false
	else:
		title.visible = false
		playing = true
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
	_send_attack_intent()
	var frozen: bool = title.visible or sim.game_over      # title backdrop / game-over screen
	var alpha: float = 1.0 if frozen else clock.advance(delta)
	var in_map: bool = map_view.visible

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
	var down: bool = sim.hero_down > 0
	hero_sprite.rotation = PI * 0.5 if down else 0.0
	hero_sprite.modulate = Color(0.6, 0.6, 0.6) if down else (Color(0.75, 0.88, 1.0) if sim.hero_cold > 0 else Color.WHITE)
	if not in_map:
		var vp := get_viewport().get_visible_rect().size / float(zoom)
		chunks.update_view(px, py, vp)
	colony_view.sim = sim
	colony_view.origin = Vector2(chunks.origin_x, chunks.origin_y)
	colony_view.cam_ux = px
	colony_view.alpha = alpha
	colony_view.hero_pos = local
	if _sent_move != Vector2i.ZERO:
		colony_view.hero_face = Vector2(_sent_move).normalized()
	_update_ghost()
	_update_gather()
	if not in_map:
		colony_view.queue_redraw()
	else:
		var pan := Vector2.ZERO
		if not hud.panel.visible:
			pan.x = int(_key(KEY_D) or _key(KEY_RIGHT)) - int(_key(KEY_A) or _key(KEY_LEFT))
			pan.y = int(_key(KEY_S) or _key(KEY_DOWN)) - int(_key(KEY_W) or _key(KEY_UP))
		map_view.pan(pan, delta)
		map_view.selected_id = selected_id
		map_view.update_frame(delta)
	night.update_frame(sim, self, delta, not in_map and not title.visible)
	hud_colony.visible = not title.visible
	hud_survival.visible = not title.visible

	if playing and not frozen and not bench_on:
		_autosave_t += delta
		if _autosave_t >= AUTOSAVE_SECONDS:
			autosave()

	_hud_timer -= delta
	if _hud_timer <= 0.0:
		_hud_timer = 0.25
		_update_hud()

func _send_move_intent() -> void:
	var m: Vector2i
	if move_override != null:
		m = move_override
	elif hud.panel.visible or map_view.visible or title.visible:
		m = Vector2i.ZERO
	else:
		m.x = int(_key(KEY_D) or _key(KEY_RIGHT)) - int(_key(KEY_A) or _key(KEY_LEFT))
		m.y = int(_key(KEY_S) or _key(KEY_DOWN)) - int(_key(KEY_W) or _key(KEY_UP))
	if m != _sent_move:
		_sent_move = m
		sim.enqueue(Commands.move(sim.tick, m.x, m.y))

## Hold F (nearest creature in reach) or hold the left button on a creature (that one).
func _send_attack_intent() -> void:
	var on := false
	var id := 0
	if not map_view.visible and not title.visible and not hud.panel.visible:
		if _attack_click_id != 0 and Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT):
			on = true
			id = _attack_click_id
		else:
			_attack_click_id = 0
		if _key(KEY_F):
			on = true
	if on != _sent_attack[0] or id != _sent_attack[1]:
		_sent_attack = [on, id]
		sim.enqueue(Commands.attack(sim.tick, on, id))

static func _key(k: Key) -> bool:
	return Input.is_physical_key_pressed(k)

func _unhandled_input(e: InputEvent) -> void:
	if title.visible:
		if e is InputEventKey and e.pressed and e.physical_keycode == KEY_ESCAPE:
			title.back()
			get_viewport().set_input_as_handled()
		return
	if map_view.visible and (e is InputEventMouseButton or e is InputEventMouseMotion):
		_map_input(e)
		return
	if e is InputEventKey and e.pressed and not e.echo:
		match e.physical_keycode:
			KEY_ESCAPE:
				if build_kind != "":
					end_build()
				elif selected_id != 0:
					deselect()
				elif map_view.visible:
					close_map()
				else:
					hud.toggle_panel()
			KEY_M: toggle_map()
			KEY_C:
				if map_view.visible:
					map_view.center_on(sim.colony.home.x + 0.5, sim.colony.home.y + 0.5)
			KEY_H:
				if map_view.visible:
					map_view.center_on(_ux / float(Defs.SUB), sim.hero_y / float(Defs.SUB))
			KEY_F1: hud_survival.help.visible = not hud_survival.help.visible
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
	load_game(quick_path)

## Load a save file into a fresh sim and switch to it. Returns false (and toasts) on failure.
func load_game(path: String) -> bool:
	var s = Sim.new()
	var err := SaveSystem.load_file(path, s)
	if err != "":
		hud.toast("Load failed: " + err)
		return false
	_attach(s)
	hud.toast("Loaded")
	return true

## New game from the title menu: the difficulty goes in as a command at tick 0.
func start_new_game(seed: int, difficulty: int) -> void:
	var s = Sim.new()
	s.new_game(seed & 0x7fffffff)
	s.enqueue(Commands.set_difficulty(0, difficulty))
	_attach(s)
	hud_survival.help.visible = true
	hud.toast("Landed on seed %d (%s)" % [s.seed, Defs.DIFFICULTY_NAMES[difficulty]])

func _attach(s) -> void:
	sim = s
	clock.sim = s
	clock.reset()
	chunks.setup(sim.world)
	_reset_view()
	end_build()
	deselect()
	close_map()
	map_view.reset(s)
	_sent_attack = [false, 0]
	_attack_click_id = 0
	title.visible = false
	hud.panel.visible = false
	playing = true
	_autosave_t = 0.0

func load_latest() -> void:
	var e := save_entries()
	if e.is_empty() or not load_game(e[0].path):
		quit_to_title()

func quit_to_title() -> void:
	if playing and not sim.game_over:
		autosave()
	playing = false
	close_map()
	end_build()
	deselect()
	hud.panel.visible = false
	title.open()

func _auto_path(i: int) -> String:
	return save_dir + "auto_%d.json" % i

func autosave() -> void:
	_autosave_t = 0.0
	var path := _auto_path(0)
	var oldest := 1 << 62
	for i in AUTOSAVE_SLOTS:
		var p := _auto_path(i)
		if not FileAccess.file_exists(p):
			path = p
			break
		var mt := FileAccess.get_modified_time(p)
		if mt < oldest:
			oldest = mt
			path = p
	var err := SaveSystem.save_file(path, sim, Settings.VERSION)
	hud.toast("Autosaved" if err == "" else "Autosave failed: " + err)

## Every save on disk (quick + autosaves), newest first: [{path, label, mtime}].
func save_entries() -> Array:
	var out: Array = []
	var paths := [quick_path]
	for i in AUTOSAVE_SLOTS:
		paths.append(_auto_path(i))
	for p in paths:
		if not FileAccess.file_exists(p):
			continue
		var mt := FileAccess.get_modified_time(p)
		var name := "Quick save" if p == quick_path else "Autosave"
		out.append({"path": p, "mtime": mt, "label": "%s   %s   saved %s" % [name, _save_info(p), _local_time(mt)]})
	out.sort_custom(func(a, b): return a.mtime > b.mtime)
	return out

static func _save_info(p: String) -> String:
	var d = JSON.parse_string(FileAccess.get_file_as_string(p))
	if typeof(d) != TYPE_DICTIONARY or typeof(d.get("info")) != TYPE_DICTIONARY:
		return "(older save)"
	var i: Dictionary = d.info
	var diff := clampi(int(i.get("difficulty", 1)), 0, 2)
	return "%s   %s   %d colonists" % [SurvivalHud.clock_text(int(i.get("day", 1)), int(i.get("day_time", 0))),
		Defs.DIFFICULTY_NAMES[diff], int(i.get("colonists", 0))]

static func _local_time(unix: int) -> String:
	var bias: int = Time.get_time_zone_from_system().get("bias", 0)
	var d := Time.get_datetime_dict_from_unix_time(unix + bias * 60)
	return "%02d/%02d %02d:%02d" % [d.month, d.day, d.hour, d.minute]

func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_CLOSE_REQUEST and playing and not bench_on and sim != null and not sim.game_over:
		autosave()

# --- Map view ----------------------------------------------------------------------------

func toggle_map() -> void:
	if map_view.visible:
		close_map()
	else:
		open_map()

func open_map() -> void:
	map_view.open(sim, _ux / float(Defs.SUB), sim.hero_y / float(Defs.SUB))
	world_root.visible = false
	_mouse_gather = false

func close_map() -> void:
	if map_view == null:
		return
	map_view.visible = false
	map_view.ghost = []
	world_root.visible = true
	_map_pressing = false
	_map_dragging = false

## Map mode mouse: wheel zooms, left/middle drag pans, a left click (no drag) picks/places.
func _map_input(e: InputEvent) -> void:
	if e is InputEventMouseButton:
		if e.pressed and e.button_index == MOUSE_BUTTON_WHEEL_UP:
			map_view.zoom_at(e.position, 1)
		elif e.pressed and e.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			map_view.zoom_at(e.position, -1)
		elif e.button_index == MOUSE_BUTTON_LEFT:
			if e.pressed:
				_map_pressing = true
				_map_dragging = false
				_map_press = e.position
			else:
				if _map_pressing and not _map_dragging:
					_map_click(e.position)
				_map_pressing = false
				_map_dragging = false
		elif e.pressed and e.button_index == MOUSE_BUTTON_RIGHT:
			if build_kind != "":
				end_build()
			else:
				deselect()
	elif e is InputEventMouseMotion:
		if e.button_mask & MOUSE_BUTTON_MASK_MIDDLE:
			map_view.drag(e.relative)
		elif e.button_mask & MOUSE_BUTTON_MASK_LEFT and _map_pressing:
			if not _map_dragging and e.position.distance_to(_map_press) > 4.0:
				_map_dragging = true
			if _map_dragging:
				map_view.drag(e.relative)
	get_viewport().set_input_as_handled()

func _map_click(sp: Vector2) -> void:
	if build_kind != "":
		_update_ghost_at(sp)
		try_place()
		return
	var id: int = map_view.pick_building(sp)
	if id != 0:
		select_building(id)
	else:
		deselect()

func _update_hud() -> void:
	if not sim.events.is_empty():
		hud.toast(sim.events[sim.events.size() - 1])     # newest message (view-only list)
		sim.events.clear()
	hud.set_status("PAUSED" if sim.paused else "%dx" % sim.speed)
	hud_colony.refresh(sim, selected_id)
	hud_survival.refresh(sim)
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
		"Creatures %d   lights %d (%s)   map chunks %d   day_time %d" % [sim.creatures.list.size(), night.light_count, night.mode, map_view.chunks_built, sim.day_time],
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
	if map_view != null:
		map_view.ghost = []
	hud_colony.set_tip("", Vector2.ZERO, true)

func try_place() -> void:
	if build_kind == "":
		return
	if map_view.visible and not map_view.can_place():
		hud.toast("Zoom the map in to place buildings")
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
	_update_ghost_at(get_viewport().get_mouse_position())

func _update_ghost_at(mp: Vector2) -> void:
	var size: Vector2i = Defs.BUILDINGS[build_kind].size
	var fx: float
	var fy: float
	if map_view.visible:
		var f: Array = map_view.screen_to_tile_f(mp)
		fx = f[0]
		fy = f[1]
	else:
		var w := screen_to_world(mp)
		fx = w[0] / Defs.TILE_PX
		fy = w[1] / Defs.TILE_PX
	# Footprint centred on the cursor.
	ghost_tile = Vector2i(posmod(floori(fx - (size.x - 1) * 0.5), Defs.WORLD_W), floori(fy - (size.y - 1) * 0.5))
	var err: String = sim.placement_error(build_kind, ghost_tile.x, ghost_tile.y)
	if map_view.visible and err == "" and not map_view.can_place():
		err = "zoom the map in to place"
	if map_view.visible:
		map_view.ghost = [build_kind, ghost_tile, err == ""]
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
	var cid := creature_at(sp)
	if cid != 0:
		_attack_click_id = cid          # hold to keep swinging at it (in reach)
		var c = sim.creatures.by_id(cid)
		if c != null:
			colony_view.hero_face = Vector2(Defs.wrap_delta_sub(c.x, sim.hero_x), c.y - sim.hero_y).normalized()
		return
	var t := screen_to_tile(sp)
	var bid = sim.world.blocked.get(Defs.tkey(t.x, t.y))
	if bid != null:
		select_building(bid)
	elif sim.can_hero_gather(t):
		_mouse_gather = true
	else:
		deselect()

## The creature drawn under a screen point (within its sprite), or 0.
func creature_at(sp: Vector2) -> int:
	var best := 0
	var best_d := 9.0 * zoom
	for c in sim.creatures.list:
		var p := sub_to_screen(c.x, c.y) + Vector2(0, -4) * zoom
		var d := p.distance_to(sp)
		if d < best_d:
			best_d = d
			best = c.id
	return best

## Screen point of a fixed-point (SUB) world position, at the copy nearest the camera.
func sub_to_screen(x: int, y: int) -> Vector2:
	var wpx := float(Defs.WORLD_W * Defs.TILE_PX)
	var ox: float = chunks.origin_x
	var oy: float = chunks.origin_y
	var cam_ux: float = camera.position.x + ox
	var wx := float(x) / SUB_PER_PX
	var d := fposmod(wx - fposmod(cam_ux, wpx) + wpx * 0.5, wpx) - wpx * 0.5
	var lx: float = cam_ux + d - ox
	var ly: float = float(y) / SUB_PER_PX - oy
	return Vector2((lx - camera.position.x) * zoom, (ly - camera.position.y) * zoom) + screen_center()

## Hold E (nearest thing in reach, the one under the mouse first) or hold the mouse on it.
func _update_gather() -> void:
	var want := -1
	if build_kind == "" and not hud.panel.visible and move_override == null and not map_view.visible \
			and sim.hero_down == 0 and not title.visible:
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
