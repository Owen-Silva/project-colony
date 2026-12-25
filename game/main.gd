extends Node
## Wires input -> commands -> sim (fixed tick) -> interpolated rendering.
## The only place that reads input. Holds no game state of its own beyond view state.
## Controls are Minecraft-like (DESIGN "Minecraft-style controls"); the HUD look is our own.

const Defs = preload("res://sim/defs.gd")
const Levels = preload("res://sim/levels.gd")   # v0.2.4 wire: placing at a level (the hand's level, ghost size, tip)
const Sim = preload("res://sim/sim.gd")
const SimClock = preload("res://sim/sim_clock.gd")
const Universe = preload("res://sim/space/universe.gd")
const Commands = preload("res://sim/commands.gd")
const SaveSystem = preload("res://sim/save_system.gd")
const Session = preload("res://net/session.gd")   # lane lockstep: multiplayer
const Names = preload("res://sim/names.gd")
const Settings = preload("res://ui/settings.gd")
const Hud = preload("res://ui/hud.gd")
const ChunkRenderer = preload("res://game/chunk_renderer.gd")
const Bench = preload("res://game/bench.gd")
const Prewarm = preload("res://game/prewarm.gd")   # lane prewarm
const Backup = preload("res://game/server_backup.gd")   # lane save-safe: undo_restore
const World = preload("res://sim/world.gd")
const ColonyView = preload("res://game/colony_view.gd")
const BridgeLayer = preload("res://game/bridge_layer.gd")
const Bridges = preload("res://sim/bridges.gd")
const ObjectLayer = preload("res://game/object_layer.gd")
const CivLayer = preload("res://game/civ_layer.gd")   # lane civs
const BorderLayer = preload("res://game/border_layer.gd")   # v0.2.3 outposts (lane out-ui): borders + hover
const Outposts = preload("res://sim/outposts.gd")   # v0.2.3 outposts: claims (road_error, the outpost ghost)
const RaidWords = preload("res://sim/army/raid_words.gd")   # first-hour: compass words (Home is ... to the west)
const CaravanLayer = preload("res://game/caravan_layer.gd")   # lane trade
const ArmyView = preload("res://game/army_view.gd")   # lane army-view
const CourierLayer = preload("res://game/courier_layer.gd")   # lane letters
const TradeScreen = preload("res://ui/trade_screen.gd")   # lane trade
const ColonyHud = preload("res://ui/colony_hud.gd")
const NightOverlay = preload("res://game/night_overlay.gd")
const SleepNode = preload("res://game/sleep.gd")   # lane qol: sleep through the night
const MapView = preload("res://game/map_view.gd")
const SurvivalHud = preload("res://ui/survival_hud.gd")
const TitleMenu = preload("res://ui/title_menu.gd")
const MpConfirm = preload("res://ui/mp_confirm.gd")   # v021-mp-menu
const DevBadge = preload("res://ui/dev_badge.gd")   # lane dev-channel
const WorldStore = preload("res://game/world_store.gd")
const WorldLock = preload("res://game/world_lock.gd")   # lane sm2-lock: one process per world folder
const UiPrefs = preload("res://ui/ui_prefs.gd")
const TargetOverlay = preload("res://ui/target_overlay.gd")
const Console = preload("res://ui/console.gd")
const Inventory = preload("res://ui/inventory.gd")
const StorageScreen = preload("res://ui/storage_screen.gd")
const Overview = preload("res://ui/overview.gd")
const EconScreen = preload("res://ui/econ/econ_screen.gd")   # lane econui: economy window (G)
const HostColony = preload("res://sim/citizens/host_colony.gd")   # lane cit-bal: the game adopts old saves
const CitUi = preload("res://ui/cit_ui.gd")   # lane cit-ui: Government + People screens (citizens on only)
const LandingLaws = preload("res://ui/landing_laws.gd")   # lane landing-laws: the first laws of a new citizens world
const Contract = preload("res://ui/contract.gd")
const Industry = preload("res://sim/industry.gd")   # the road rule (ROAD_COVER) for the road tool ghost
const WaypointDialog = preload("res://ui/waypoint_dialog.gd")       # mapfog
const WaypointMarkers = preload("res://game/waypoint_markers.gd")   # mapfog
const TechScreen = preload("res://ui/tech_screen.gd")   # stage 3 research tree (R)
const MenuRegistry = preload("res://ui/menu_registry.gd")   # lane menubar: the 9 menus behind keys 1-9
const GameMenuBar = preload("res://ui/menu_bar.gd")
const MINIMAP_PATH := "res://game/minimap.gd"   # map lane's minimap: added to the HUD (N toggles) when the file exists
const MeView = preload("res://game/me_view.gd")   # MP-VIEW: the view's reads of one player's things (me = my pid)
const Player = preload("res://sim/player.gd")
const ServerMain = preload("res://game/server_main.gd")   # lane server-mode: --server <id> (a headless world host)
const DiploScreen = preload("res://ui/diplo_screen.gd")   # civs-c2
const GTheme = preload("res://ui/game_theme.gd")
const LettersUI = preload("res://ui/letters/letters_ui.gd")   # lane letters-ui: letters by courier (multiplayer only)
const LettersView = preload("res://ui/letters/letters_view.gd")
const AD = preload("res://sim/army/army_defs.gd")

## World scale contract (art phase 2): Defs.TILE_PX = 32 art px per tile; zoom = screen px per art px.
## Players step through ZOOM_PRESETS (F5 cycles, Ctrl+wheel steps): >= 1x is pixel-crisp (nearest),
## < 1x is the strategy view (mipmapped, linear). ZOOM_MAX is only the clamp for code (tests, shots).
const ZOOM_PRESETS := [0.25, 0.5, 1.0, 2.0, 3.0]
const ZOOM_MIN := 0.25
const ZOOM_MAX := 6.0
const ZOOM_DEFAULT := 2.0
const ORIGIN_SHIFT_PX := 8192.0
const SUB_PER_PX := Defs.SUB / Defs.TILE_PX
const AUTOSAVE_SECONDS := 180.0   # real seconds between autosaves (and one on quit)
const AUTOSAVE_SLOTS := 3         # dev games without a world (--no-title): auto_0..auto_2 in save_dir
const LOAD_NOTE_MS := 12000       # how long a load fallback note / a failed Save & Quit stays on screen (a toast is 2.5 s)
const QUIT_RETRY_MS := 20000      # a failed Save & Quit keeps you in the world; pressing it again within this leaves
const BREAK_REACH := 5            # tiles (Chebyshev): break/gather, take down a building (capped by Defs.HERO_REACH)
const PLACE_REACH := 8            # tiles: place, open/use a building (the map view places anywhere in the build zone)
const DECON_HOLD_S := 1.6         # hold left on your own building this long to take it down
const BRIDGE_BUSY := "Step off the bridge first"   # v030-clicks 2: my hero or a soldier of mine is on the deck
const SPRINT_TAP_S := 0.3         # double-tap W within this to sprint
const STOW_DB := -9.0                 # lane mp-ux: the Q stow click, this many dB under ui_click (soft, same ui bus)
const RECENT_MAX := 1             # lane qol: the off-hand slot (Owen 12-06: "only one thing at a time similar to minecrafts off hand")

var uni   # SPACE: every world of this game (sim/space/universe.gd): the clock, the saves and hosting take this one
## SPACE: the world I see and act on, one of uni's. A Sim uni does not hold yet starts a universe of its own.
var sim:
	set(v):
		sim = v
		if v == null or uni == null or uni.id_of(v) < 0:
			uni = Universe.around(v)
## MP-VIEW: my pid (net/MP_CONTRACT.md 2): net.my_pid in a session, else the --me=K debug flag, else 0. Set in _attach
## (and at boot); a change hands it to every view that declares `var me := 0` (_push_me). Never derive it elsewhere.
var me_flag := _arg("me")   # the --me=K debug flag ("" = off; tests set it): view (and HUD) as player K with no session
var me := 0:
	set(v):
		if v != me:
			me = v
			if is_inside_tree():
				_push_me()
var clock
var settings
var sfx: Node                   # lane sfx: game/audio/sfx.gd
var sfx_events: Node            # lane sfx: game/audio/sfx_events.gd (buttons, hero, creatures, citizens, break_fx)
var ambience: Node              # lane sfx: game/audio/ambience.gd (day/night, storm, biome, water, fire beds)
var prefs
var hud
var chunks
var hero_sprite: AnimatedSprite2D   # drawn + animated by colony_view (y-sorted with the world)
var camera: Camera2D
var zoom := ZOOM_DEFAULT

var move_override = null     # Vector2i set by the bench instead of the keyboard
var mouse_override = null    # Vector2 screen point used instead of the real cursor (tests)
var _sent_move := Vector2i.ZERO
var _sent_gait := "walk"
var _seen_x := 0             # last wrapped hero x we saw (SUB)
var _ux := 0                 # unwrapped hero x (SUB): keeps counting past the seam
var _frame_ms := 0.0
var _worst_frame_ms := 0.0
var _hud_timer := 0.0
var _was_dark := false   # lane v021-ownerflags: last frame was fully asleep (sleep.world_hidden)
var render_px := Vector2.ZERO   # last drawn hero position in unwrapped world px (debug/bench)
var laps := 0
var quick_path: String = SaveSystem.QUICK_PATH   # dev save (no key; tests and scripts)

# Colony view state (client-side only; every change to the colony goes through commands).
var colony_view
var bridge_layer               # v0.2.2: bridges drawn under the shadows / y-sorted world (game/bridge_layer.gd)
var break_fx                  # game/break_fx.gd (pooled break / fall / collapse FX)
var hud_colony
var build_kind := ""          # the building in hand ("" = empty hand); picked in Build (1 / E)
var build_lv := -1            # v0.2.4 wire (doc 3.9): its level (-1 = the kind's own base level: place sends no "lv")
var _hand_lv := {}            # kind -> the level last picked for it on the Build dock's level strip
var ghost_tile := Vector2i.ZERO
var ghost_ok := false
var selected_id := 0
var _sent_gather := -1
var _sent_gather_tick := -10

# Hands + the menu bar (lane menubar: keys 1-9 open menus; buildings come from the Build picker).
var recent: Array = []        # lane qol: the off-hand ([] or [building id]; saved in meta.json as "recent")
var menus                     # ui/menu_registry.gd: what each of the 9 bar slots opens
var menu_bar                  # ui/menu_bar.gd (= hud_colony.menu_bar)
var gait := "walk"            # walk / sprint / sneak (sent with the move intent)
var _held := {}               # physical keycode -> pressed (tracked from events; tests can feed _input)
var _w_down := false
var _w_tap_t := -10.0
var _sprint_latched := false
var _left_held := false
var _left_mode := ""          # "", "gather", "attack" (a creature), "swing" (nearest in reach), "decon"
var _left_dig := false        # lane v021-qol2: the gather press began on a stump (holding on digs stumps; else it never does)
var _decon_id := 0
var decon_t := 0.0            # seconds held on the building being taken down
var _place_held := false   # simp-a: left held with a building in hand (drag keeps placing)
var _last_place := Vector2i(-1000000000, 0)
## Lane fs-int (b): the footprint and kind just placed. While the ghost stays on it, the sim's "overlaps a building" for
## that very building is not an error: the ghost hides and the tip says "Placed". Cleared once the ghost reaches a new tile.
var _placed_tile := Vector2i(-1000000000, 0)
var _placed_kind := ""
var hud_hidden := false
var _was_sky := false                  # SPACE: the flight filled the window in the last frame
var screenshot_dir := "user://screenshots/"
var shots_requested := 0
var last_screenshot := ""
var _now := 0.0               # seconds since start (frame deltas; deterministic in tests)
var _menu_paused := false     # the Esc menu paused the sim (so Resume unpauses)

# Stage 1B view state.
var show_title := true        # false: straight into a game (tests, --bench, --no-title)
var playing := false          # a real game is running (not the title)
var bench_on := false
const MINIMAP_HZ := 30.0
var _minimap_t := 0.0
var _minimap_over_panel := false   # N pressed with a building panel open: the minimap shows over it until it closes
var prof := {}                 # bench profiling: section -> total usec (main._process parts)
var world_root: Node2D
var objects                   # game/object_layer.gd (trees, bushes, rocks, crops, decor)
var civ_layer                 # lane civs: game/civ_layer.gd (other civilizations' settlements)
var border_layer              # v0.2.3 outposts (lane out-ui): game/border_layer.gd (land borders, hover)
var caravan_layer             # lane trade: game/caravan_layer.gd (other civilizations' trade caravans)
var army_view                 # lane army-view: game/army_view.gd (soldiers, bandits, beasts, walls, camps, shots, raid cue)
var courier_layer             # lane letters: game/courier_layer.gd (letter couriers walking between colonies)
var ysort: Node2D             # shared y-sort parent: object rows, buildings, colonists, creatures, hero
var night                     # game/night_overlay.gd
var sleep                     # lane qol: game/sleep.gd (Sleep card, dim, fast night)
var map_layer: CanvasLayer
var map_view                  # game/map_view.gd
var hud_survival              # ui/survival_hud.gd
var title                     # ui/title_menu.gd
var save_dir := "user://saves/"   # legacy 1B saves (migrated into worlds) and dev autosaves
var _autosave_t := 0.0
var _quit_fail_ms := -1000000     # Time.get_ticks_msec() of the last Save & Quit whose save failed
var _sent_attack := [false, 0]
var _attack_click_id := 0     # creature clicked with the left button (held = keep swinging)
var _map_press := Vector2.ZERO
var _map_pressing := false
var _map_dragging := false

# Worlds and screens.
var worlds_dir := "user://worlds/"   # tests point this elsewhere
var world_store
var world_id := ""            # "" = a dev game with no world folder
var net = null                # lane lockstep: net/session.gd while a multiplayer world runs (host or guest)
var host_pvp := true          # MP-UI hand-off 3: the title's PvP choice when this machine hosts (saved with the world)
var host_port: int = Session.PORT   # lane server-mode: the port host_world listens on (tests pick a free one)
var load_error := ""          # lane server-mode: why the last play_world failed ("" = it loaded)
var mp_key := ""              # lane server-mode: tests/tools: the session's player key ("" = this install's key)
var server_argv: Array = []    # lane server-mode: tests: the --server args instead of OS.get_cmdline_user_args()
var server_quit: Callable      # lane server-mode: tests: called with the exit code instead of get_tree().quit
var server_spawn: Callable     # lane server-mode: tests: (exe, args) -> pid instead of OS.create_process (never spawns)
var server = null              # lane server-mode: game/server_main.gd when this process is a server (no title, no view)
var _srv_pid := 0              # Host as a server: the server process we started and are joining (0 = none)
var _srv_until := 0            # ... give up joining it at this Time.get_ticks_msec()
var _srv_retry_at := 0         # ... next connection try while it starts
var _srv_port := 0             # lane sm2-lock: ... its port (0 = host_port; a running server found by its lock has its own)
var _srv_own := 0              # lane sm2-lock: the server process this game started (its admin's quit stops it)
var _srv_in := 0               # lane sm2-lock: instance id of the session joined to that server (0 = none)
var _lock_id := ""             # lane sm2-lock: the world whose "game" WorldLock this game holds ("" = none)
var _srv_own_port := 0         # lane prewarm: the port of the server this game started (_srv_own)
var _srv_own_world := ""       # lane prewarm: ... and its world
var _stopper = null            # lane prewarm: a session that joined that server only to ask it to stop
var _stop_until := 0           # ... give up at this Time.get_ticks_msec()
var _stop_asked := false       # ... the stop went out
var _stop_ended := false       # ... the server closed the session (it stopped)
var _quit_when_stopped := false   # ... the window was closed: quit once the stopper is done
var game_quit: Callable        # lane prewarm: tests: called instead of get_tree().quit() when the window closes
var mp_confirm                 # v021-mp-menu: ui/mp_confirm.gd, the yes / no questions (server still running, players in)
var _stop_own_target := true   # v021-mp-menu: the stopper asks the server this game started (else one found by its lock)
var _stop_world := ""          # ... the title's Stop server asked for this world (its line says how it went)
var planet_name := ""
var _play_t := 0.0
var target                    # ui/target_overlay.gd
var console                   # ui/console.gd
var helper                    # ui/helper/helper_panel.gd: the "?" helper (F4), lane helper
var inventory                 # ui/inventory.gd
var storage_screen            # ui/storage_screen.gd
var space_ui                  # SPACE: game/space_ui.gd, the owner of every space screen
var overview                  # ui/overview.gd
var econ_screen               # ui/econ/econ_screen.gd (lane econui)
var cit_ui                    # ui/cit_ui.gd (lane cit-ui)
var landing_laws              # ui/landing_laws.gd (lane landing-laws): open = the sim does not advance
var trade_screen              # lane trade: ui/trade_screen.gd (the menu bar's slot 7 reads this exact name)
var army_screen               # army-ui: ui/army_screen.gd (the menu bar's "army" entry reads this exact name)
var squad_chips               # army-ui: ui/squad_chips.gd (my squads; the squad selection)
var army_overlay              # army-ui: ui/map_overlays.gd (rings, order paths, right-click orders, army placement)
var minimap                   # game/minimap.gd (map lane) or null
var wp_dialog                 # mapfog: ui/waypoint_dialog.gd
var civ_desk = null           # civs-c2: single player's Diplomacy desk (civilizations only), made when first opened
var letters_ui = null         # lane letters-ui: ui/letters/letters_ui.gd, made on the first multiplayer attach (never in SP)
var wp_markers                # mapfog: game/waypoint_markers.gd
var qol_wp = preload("res://game/qol_wp.gd").new()   # lane qol-wp: death-waypoint toggle -> sim, Surveying coordinates line
var tech_screen               # ui/tech_screen.gd (R toggles; modal like the inventory)
var _road_ghost               # RoadGhost: the road tool's 1x1 ghost (colony_view draws building ghosts)
var selection                 # game/selection_layer.gd (lane orders): colonist selection + direct orders
var world_fog                 # game/world_fog.gd (lane world-fog): the map's fog over the world view
var ground_items              # game/ground_items_layer.gd (lane hauling): piles on the ground + carried loads / carts
var command                   # lane command: game/command_mode.gd (V: free camera, area tools)
var build_mode                # lane buildmode: game/build_mode.gd (1: free camera + docked picker, place anywhere in the zone)

func _ready() -> void:
	if _arg("print-user-dir") != "":           # lane dev-channel: test-only proof of which user dir this build uses
		print("USER DIR: %s (%s)" % [OS.get_user_data_dir(), ProjectSettings.get_setting("application/config/version", "")])
	if not get_tree().node_added.is_connected(GTheme.wrap_tooltip):   # lane nits: no tooltip wider than the screen;
		get_tree().node_added.connect(GTheme.wrap_tooltip)            # the tree outlives this scene: connect once
	settings = Settings.new()
	settings.load_cfg()
	settings.apply()
	if Settings.boot_window_mode():   # v021-simp-title: the saved Display mode, real launches only (never harnesses/tests)
		settings.apply_window_mode()
		Session.own_player_id()   # lane net-key: a first launch makes this player's key now, on a worker, long before a join
	prefs = UiPrefs.new()
	prefs.load_cfg()
	HostColony.adopt_old_saves = true   # lane cit-bal: old saves load as citizens worlds in the game (off in tools/tests)
	world_store = WorldStore.new(worlds_dir)
	# Lane server-mode: `-- --server <world_id>`: this process hosts that world headless (game/server_main.gd) and
	# builds no view, HUD or title. The normal game below is untouched.
	var sargs: Array = server_argv if not server_argv.is_empty() else Array(OS.get_cmdline_user_args())
	if ServerMain.wanted(sargs):
		set_process(false)
		set_process_input(false)
		set_process_unhandled_input(false)
		server = ServerMain.new()
		server.main = self
		server.args = sargs
		server.real = server_argv.is_empty()
		add_child(server)
		return
	bench_on = _arg("bench") != ""
	if bench_on or _arg("no-title") != "" or _arg("game-shots") != "" or _arg("mp-shots") != "" or _arg("biome-shots") != "":
		show_title = false
	var seed := _arg("seed").to_int() if _arg("seed") != "" else _random_seed()
	seed = seed & 0x7fffffff
	sim = Sim.new()
	# BIO-GEN: the boot world (bench, shots, --seed) is gen 1 unless --worldgen=2 (Create New World lands Sim.GEN_GAME)
	var gen := 2 if _arg("worldgen") == "2" else 1
	if bench_on:
		sim.new_game(seed, Defs.WORLD_W - 3, Sim.seam_row(World.new(seed, gen), 12, 16), gen)   # colony on the seam
	else:
		sim.new_game(seed, -1, -1, gen)
	if _arg("mp-players") != "":   # MP-VIEW debug: N colonies in the boot world (bench, shots), before the first attach
		add_debug_players(sim, _arg("mp-players").to_int())
	me = _pick_me()                # MP-VIEW: --me=K (no session at boot); pushed to the views at the end of _ready
	clock = SimClock.new(uni)

	# World layers, bottom to top: terrain chunks, object shadows + grass decor, actor/building
	# shadows, the y-sorted world (trees, buildings, colonists, creatures, hero), ambient life, overlay.
	world_root = Node2D.new()
	add_child(world_root)
	chunks = ChunkRenderer.new()
	world_root.add_child(chunks)
	objects = ObjectLayer.new()
	world_root.add_child(objects)
	civ_layer = CivLayer.new(); civ_layer.main = self; world_root.add_child(civ_layer)   # lane civs
	caravan_layer = CaravanLayer.new(); caravan_layer.main = self; world_root.add_child(caravan_layer)   # lane trade (shadows here, walkers in ysort)
	courier_layer = CourierLayer.new(); courier_layer.main = self; world_root.add_child(courier_layer)   # lane letters (shadows + x-ray here, couriers in ysort, labels/hover on CanvasLayer 2)
	bridge_layer = BridgeLayer.new(); bridge_layer.main = self; world_root.add_child(bridge_layer)   # v0.2.2 bridges (under shadows + walkers)
	var shadow_layer := Node2D.new()
	world_root.add_child(shadow_layer)
	ysort = Node2D.new()
	ysort.y_sort_enabled = true
	world_root.add_child(ysort)
	objects.ysort = ysort
	chunks.objects = objects
	chunks.setup(sim.world)
	# --- lane army-view: the army in the world (view only, reads the sim; game/army_view.gd).
	# Units, corpses, walls and camps are canvas items y-sorted inside ysort; the node itself draws health bars,
	# banners, shots and the raid cue above ysort and below the ambient / night layers. Fed in _process, reset with the view.
	army_view = ArmyView.new(); army_view.main = self; army_view.ysort = ysort; world_root.add_child(army_view)
	var ambient_layer := Node2D.new()
	world_root.add_child(ambient_layer)
	border_layer = BorderLayer.new(); border_layer.name = "BorderLayer"; border_layer.main = self; world_root.add_child(border_layer)   # v0.2.3 outposts: above the world, under the colony overlays
	colony_view = ColonyView.new()
	colony_view.sim = sim
	colony_view.objects = objects
	colony_view.attach(ysort, shadow_layer, ambient_layer)
	world_root.add_child(colony_view)
	hero_sprite = colony_view.hero_node
	selection = preload("res://game/selection_layer.gd").new()   # lane orders
	selection.setup(self)
	command = preload("res://game/command_mode.gd").new()   # lane command:
	command.setup(self)
	build_mode = preload("res://game/build_mode.gd").new()   # lane buildmode:
	build_mode.setup(self)
	break_fx = preload("res://game/break_fx.gd").new()   # lane breakfx: things break realistically (view only)
	world_root.add_child(break_fx)
	world_root.move_child(break_fx, colony_view.get_index())
	break_fx.setup(colony_view, objects, ysort)
	ground_items = preload("res://game/ground_items_layer.gd").new()   # lane hauling: piles + carriers (view only)
	ground_items.setup(self)
	ground_items.hide_trunk = func(t: Vector2i) -> bool: return break_fx.owns_tree(t)   # hauling <-> breakfx: a falling tree owns its tile until it lands
	break_fx.felled.connect(func(t: Vector2i, h: int) -> void: break_fx.release(h); ground_items.refresh_tile(t))
	camera = Camera2D.new()
	world_root.add_child(camera)
	camera.make_current()
	_set_zoom(zoom)
	night = NightOverlay.new()
	add_child(night)
	night.setup(world_root, "2d" if _arg("lights") == "2d" else "mask")
	sleep = SleepNode.new()          # lane qol
	add_child(sleep)
	sleep.setup(self)
	map_layer = CanvasLayer.new()
	map_layer.layer = 3
	add_child(map_layer)
	map_view = MapView.new()
	map_layer.add_child(map_view)
	map_view.visible = false
	map_view.reset(sim)
	world_fog = preload("res://game/world_fog.gd").new()   # lane world-fog: unexplored land fogged in the world view too
	world_fog.setup(self)
	selection.z_index = 2   # lane world-fog: the selection UI draws over the fog (z 1)
	target = TargetOverlay.new()
	target.main = self
	add_child(target)

	hud = Hud.new()
	hud.settings = settings
	hud.prefs = prefs
	add_child(hud)
	hud.quit_to_title.connect(quit_to_title)
	hud.resume_pressed.connect(close_menu)
	hud_colony = ColonyHud.new()
	add_child(hud_colony)
	hud_colony.workers_delta.connect(_on_workers_delta)
	hud_colony.cancel_pressed.connect(request_cancel_selected)
	hud_colony.close_pressed.connect(deselect)
	hud_colony.place_pressed.connect(_on_panel_place)   # lane simp-a: the red line's "Place dock"
	hud_colony.levels.paint_district.connect(command.start_district)   # lane tower2
	hud_colony.command.connect(_enqueue_ui_command)   # the building panel's automation rules
	hud_survival = SurvivalHud.new()
	add_child(hud_survival)
	hud_survival.bars_under(hud_colony.panel)
	hud_survival.load_last_pressed.connect(load_latest)
	hud_survival.title_pressed.connect(quit_to_title)
	_add_screens()
	_add_minimap()
	_add_waypoints()   # mapfog
	helper = preload("res://ui/helper/helper_panel.gd").attach(self)   # lane helper: "?" panel, F4
	_setup_menus()
	cit_ui = CitUi.attach(self)   # lane cit-ui: swaps slots 4 and 6 in a citizens world
	landing_laws = LandingLaws.new()   # lane landing-laws
	landing_laws.sim_getter = func(): return sim
	add_child(landing_laws)
	landing_laws.command.connect(_enqueue_ui_command)
	landing_laws.closed.connect(func(): hud_survival.show_help())   # the controls card waits for the laws
	landing_laws.root.visibility_changed.connect(func(): hud.status_off("landing", landing_laws.root.visible))
	var done_alerts: Node = load("res://game/alerts.gd").new()   # lane qol-alerts: toast + chime when things finish
	done_alerts.main = self
	add_child(done_alerts)
	sfx = load("res://game/audio/sfx.gd").new()   # lane sfx: sound effects (view-only; Sfx.current for other nodes)
	add_child(sfx)
	sfx.attach_world(world_root)
	sfx_events = load("res://game/audio/sfx_events.gd").new()
	sfx_events.main = self
	add_child(sfx_events)
	ambience = load("res://game/audio/ambience.gd").new()
	ambience.main = self
	add_child(ambience)
	load("res://ui/world_requests.gd").attach(self)   # lane sm2-net: players' WORLD requests (Allow / Deny)

	space_ui = load("res://game/space_ui.gd").attach(self)   # SPACE: every space screen

	title = TitleMenu.new()
	title.store = world_store
	title.settings = settings
	title.prefs = prefs
	title.seed_hint = _arg("seed")
	add_child(title)
	if DevBadge.wanted():                      # lane dev-channel: "DEV <sha> <date>" (dev builds only)
		add_child(DevBadge.new())
	title.new_world.connect(_on_new_world)
	title.play_world.connect(play_world)
	title.host_world.connect(host_world)       # lane lockstep
	title.server_world.connect(run_server)     # lane server-mode: Host as a server
	title.join_world.connect(join_world)
	_wire_mp_menu()   # v021-mp-menu (Quit asks first while a server this game started runs)
	_reset_view()
	chunks.warm()
	_sync_hand()
	if show_title:
		var n: int = world_store.migrate_legacy(save_dir)
		if n > 0:
			print("Project Colony: migrated %d stage-1B save(s) into worlds" % n)
		title.open()
		playing = false
		# BIO-INT: the boot world is gen 1; load the biome recipe scripts on the loader threads while the title is
		# up, so the first Create New World / gen 2 load does not load them on the main thread (~0.75 s freeze).
		ChunkRenderer.Bake.preload_recipes()
	else:
		title.visible = false
		playing = true
		planet_name = WorldStore.shown_planet(_arg("planet"), sim.seed)   # lane v021-names: --planet=, else the seed's
		hud_survival.set_planet(planet_name)
	print("Project Colony: seed %d, hero tile %s" % [sim.seed, sim.hero_tile()])
	if bench_on:
		var b = Bench.new()
		b.main = self
		b.seconds = maxf(10.0, _arg("bench").to_float()) if _arg("bench") != "1" else 40.0
		b.shot = _arg("shot") != ""
		b.fixed_zoom = _arg("bench-zoom").to_float()
		b.off = _arg("bench-off").split(",", false)
		b.ab = _arg("bench-ab")   # profiling: main members to hide (night, chunks, ysort, ...)
		b.hudcheck = _arg("bench-hudcheck")
		b.terraincheck = _arg("bench-terraincheck")
		b.badgecheck = _arg("bench-badge")
		b.draws_probe = _arg("bench-draws") != ""
		add_child(b)
	if _arg("game-shots") != "" and ResourceLoader.exists("res://tools/game_shots.gd"):
		var gs = load("res://tools/game_shots.gd").new()
		gs.main = self
		gs.out_dir = _arg("game-shots")
		add_child(gs)
	if _arg("mp-shots") != "" and ResourceLoader.exists("res://tools/mp_view_shots.gd"):   # MP-VIEW: lane D's shots tool
		var ms = load("res://tools/mp_view_shots.gd").new()
		ms.main = self
		ms.out_dir = _arg("mp-shots")
		add_child(ms)
	if _arg("biome-shots") != "" and ResourceLoader.exists("res://tools/biomeview_shots.gd"):   # lane v021-biomeview
		var bs = load("res://tools/biomeview_shots.gd").new()
		bs.main = self
		bs.out_dir = _arg("biome-shots")
		add_child(bs)
	_push_me()   # MP-VIEW: every view (and the shots tool) starts with my pid

## MP-VIEW debug (--mp-players=N, 2..Player.MAX; tests too): grow the world to N players, each new colony landing
## round player 0's home (find_landing from a fixed offset per pid: the same seed always gives the same spots).
## Player k gets colour k and no name ("Player k+1"). Uses only the sim's public add_player / find_landing.
## mp-bench: the offsets are MP_DEBUG_SPACING (160) tiles apart on a grid, so every pair of lands (radius
## COLONY_RADIUS 64 round each crate) is disjoint and every colony builds in full, as on a real friends server
## (the old 32-tile offsets put players 1+ inside player 0's land: the bench's N colonies were nearly empty).
## Player k tries offset k-1 first, then the later ones in table order, and takes the first landing whose land
## stays clear of every home so far (find_landing may drift up to its widest ring); none clear: offset k-1's spot.
const MP_DEBUG_SPACING := 160
const MP_DEBUG_OFFSETS := [Vector2i(MP_DEBUG_SPACING, 0), Vector2i(-MP_DEBUG_SPACING, 0),
	Vector2i(0, MP_DEBUG_SPACING), Vector2i(0, -MP_DEBUG_SPACING), Vector2i(MP_DEBUG_SPACING, MP_DEBUG_SPACING),
	Vector2i(-MP_DEBUG_SPACING, -MP_DEBUG_SPACING), Vector2i(MP_DEBUG_SPACING, -MP_DEBUG_SPACING),
	Vector2i(-MP_DEBUG_SPACING, MP_DEBUG_SPACING)]
static func add_debug_players(s, n: int) -> void:
	var h: Vector2i = s.players[0].colony.home if s.players[0].colony != null else s.hero_tile()   # SPACE: no colony
	for k in range(s.players.size(), clampi(n, 1, Player.MAX)):
		var at := Vector2i(-1, -1)
		for i in range(k - 1, MP_DEBUG_OFFSETS.size()):
			var o: Vector2i = MP_DEBUG_OFFSETS[i]
			var spot: Vector2i = s.find_landing(posmod(h.x + o.x, Defs.WORLD_W), h.y + o.y)
			if at.x < 0:
				at = spot                                # offset k-1's spot: the fallback
			var clear := true
			for p in s.players:
				if p.colony != null and Defs.tile_dist(spot, p.colony.home) <= 2 * Defs.COLONY_RADIUS:
					clear = false
					break
			if clear:
				at = spot
				break
		if s.add_player("", "", k, at) == null:
			push_warning("--mp-players: no colony for player %d" % k)
			return

func _add_screens() -> void:
	console = Console.new()
	add_child(console)
	console.command.connect(_enqueue_ui_command)
	inventory = Inventory.new()
	add_child(inventory)
	inventory.picked.connect(_on_picked)
	inventory.reserve_art = GameMenuBar.RESERVE_ART     # the Build picker sits above the menu bar
	hud.add_window(inventory.panel)                     # the invite line keeps off the picker's tiles
	storage_screen = StorageScreen.new()
	add_child(storage_screen)
	storage_screen.command.connect(_enqueue_ui_command)
	storage_screen.building_pressed.connect(_storage_to_panel)
	overview = Overview.new()
	add_child(overview)
	trade_screen = TradeScreen.new()   # lane trade (menu bar slot 7: _setup_menus registers it by this member name)
	trade_screen.sim = sim
	add_child(trade_screen)
	trade_screen.command.connect(_enqueue_ui_command)
	trade_screen.agreements.connect(open_diplomacy)   # civs-c2
	tech_screen = TechScreen.new()
	add_child(tech_screen)
	tech_screen.command.connect(_enqueue_ui_command)
	econ_screen = EconScreen.new()
	add_child(econ_screen)
	econ_screen.command.connect(_enqueue_ui_command)
	econ_screen.sim_getter = func(): return sim
	GameMenuBar.fit_above(overview.root)               # menu bar screens stop above the bar (it stays clickable)
	GameMenuBar.fit_above(tech_screen.root)
	GameMenuBar.fit_above(trade_screen.root)   # lane trade
	# The speed/zoom badge (hud, layer 10) drew over these screens (layer 8): it hides while one is open.
	for scr in [inventory, storage_screen, overview, tech_screen, econ_screen, trade_screen]:   # lane econui, lane trade
		var r: Control = scr.root
		r.visibility_changed.connect(func(): hud.status_off("screen%d" % r.get_instance_id(), r.visible))
	_army_ui_init()   # army-ui

## Minimap hook: the map lane's game/minimap.gd joins the HUD when it exists (N toggles it).
func _add_minimap() -> void:
	if not ResourceLoader.exists(MINIMAP_PATH):
		return
	minimap = load(MINIMAP_PATH).new()
	if minimap is Control:
		hud_colony.root.add_child(minimap)
		hud_colony.cache_extra(minimap)        # perf: drawn from a cached texture, re-rendered when it redraws
	else:
		add_child(minimap)
	minimap.set_process(false)                 # perf: main runs its _process at MINIMAP_HZ (see _process)
	_setup_minimap()
	minimap.visible = prefs.minimap

func _setup_minimap() -> void:
	if minimap != null and minimap.has_method("setup"):
		minimap.setup(sim, map_view)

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
	var hx: int = _eye_x()   # MP-VIEW: the camera follows MY hero (pid 0 = the compat fields)
	_seen_x = hx
	_ux = hx
	laps = 0
	_hand_lv.clear()       # lane fix-1222: a level picked in one world may be locked in the next
	if build_mode != null and build_mode.dock != null:
		build_mode.dock.reset_picks()
	chunks.clear()
	colony_view.reset()
	bridge_layer.reset()   # v0.2.2
	civ_layer.reset()   # lane civs
	if border_layer != null:
		border_layer.reset()   # v0.2.3 outposts
	caravan_layer.reset()   # lane trade
	army_view.reset()   # lane army-view
	courier_layer.reset()   # lane letters
	chunks.set_origin(snappedf(hx / float(SUB_PER_PX), ChunkRenderer.CHUNK_PX), snappedf(_eye_y() / float(SUB_PER_PX), ChunkRenderer.CHUNK_PX))
	_sent_move = Vector2i.ZERO
	_sent_gait = "walk"

## goal: the zoom a camera glide ends at (z is one step of it); left out: z is a jump.
func _set_zoom(z: float, goal := -1.0) -> void:
	var was := zoom
	zoom = clampf(z, ZOOM_MIN, ZOOM_MAX)
	if zoom <= ZOOM_MIN + 0.001 and (was > ZOOM_MIN + 0.001 or _zoom_floor_at < 0.0):
		_zoom_floor_at = _now       # lane qol: the overscroll beat starts
	elif zoom > ZOOM_MIN + 0.001:
		_zoom_floor_at = -1.0
	camera.zoom = Vector2(zoom, zoom)
	# >= 1x: nearest (crisp art pixels); < 1x: mipmapped strategy view (no shimmer).
	world_root.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST if zoom >= 1.0 else CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	chunks.set_zoom(zoom, clampf(goal, ZOOM_MIN, ZOOM_MAX) if goal > 0.0 else -1.0)
	colony_view.set_zoom(zoom)

## Lane qol (Owen 12-06: "when you zoom out to the max you can see more then loads in on the map"): one more
## zoom-out step at the farthest world zoom slides into the map. The map opens at its closest step, which is the
## same scale as the world at ZOOM_MIN (8 screen px per tile), centred on the same tile, fades in over the world
## (MAP_SLIDE_S), then eases out one more map step; the map draws (and loads) far more of the world from there.
## One zoom-in step at the map's closest step slides back out to the world (hero view, farthest zoom).
const MAP_SLIDE_S := 0.25
const MAP_OVERSCROLL_S := 0.2   # a zoom-out notch within this long of reaching the farthest zoom stops there (a fast
								# scroll lands on 0.25x first; the next notch after a beat slides into the map)
var _map_slide: Tween
var _world_under_map := false   # the world keeps drawing under the map while it fades in / out
var _zoom_floor_at := -1.0      # _now when the zoom reached ZOOM_MIN (-1 = not there)

func zoom_out_to_map() -> void:
	if map_view.visible:
		return
	var c := screen_to_world(screen_center())
	press_menu(menus.slot_of("map"))           # the map menu (closes any other menu, as M / 3 do)
	if not map_view.visible:
		return
	map_view.set_zoom_index(MapView.ZOOMS.size() - 1)
	map_view.center_on(float(c[0]) / Defs.TILE_PX, float(c[1]) / Defs.TILE_PX)
	_slide_map(true)

func zoom_in_from_map() -> void:
	if not map_view.visible:
		return
	_set_zoom(ZOOM_MIN)
	_slide_map(false)

## Lane qol: stop a running slide and leave the map fully drawn (no world under it).
func _end_map_slide() -> void:
	if _map_slide != null and _map_slide.is_valid():
		_map_slide.kill()
	_world_under_map = false
	map_view.modulate.a = 1.0

func _slide_map(into: bool) -> void:
	if _map_slide != null and _map_slide.is_valid():
		_map_slide.kill()
	world_root.visible = true                   # the world stays under the map while it fades
	_world_under_map = true
	map_view.modulate.a = 0.0 if into else 1.0
	_map_slide = create_tween()
	_map_slide.tween_property(map_view, "modulate:a", 1.0 if into else 0.0, MAP_SLIDE_S)
	if into:
		var nxt: int = MapView.ZOOMS.size() - 2
		_map_slide.tween_callback(func() -> void:
			_world_under_map = false
			if map_view.visible:
				world_root.visible = false
				map_view.set_zoom_index(nxt)
				map_view.ppt = MapView.ZOOMS[nxt + 1])
		_map_slide.tween_property(map_view, "ppt", float(MapView.ZOOMS[nxt]), MAP_SLIDE_S).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
	else:
		_map_slide.tween_callback(func() -> void:
			_world_under_map = false
			if map_view.visible:
				press_menu(menus.slot_of("map"))   # closes it the menu way
			map_view.modulate.a = 1.0)

## F5: the next zoom preset above the current zoom (wraps to the first).
func cycle_zoom() -> void:
	for z: float in ZOOM_PRESETS:
		if z > zoom + 0.001:
			_set_zoom(z)
			return
	_set_zoom(ZOOM_PRESETS[0])

## Ctrl+wheel: one preset in or out (stops at the ends).
func step_zoom(zoom_in: bool) -> void:
	var i := ZOOM_PRESETS.size() - 1 if zoom_in else 0
	if not zoom_in and zoom <= ZOOM_MIN + 0.001:   # lane qol: past the farthest zoom = the map (after a beat)
		if _zoom_floor_at >= 0.0 and _now - _zoom_floor_at >= MAP_OVERSCROLL_S:
			zoom_out_to_map()
		return
	for j in ZOOM_PRESETS.size():
		var z: float = ZOOM_PRESETS[j]
		if zoom_in and z > zoom + 0.001:
			i = j
			break
		if not zoom_in and z < zoom - 0.001:
			i = j
	_set_zoom(ZOOM_PRESETS[i])

# --- Frame ----------------------------------------------------------------------

## Lane cit-bal: a freed game (tests) leaves old-save adoption at the sim's default (off).
func _exit_tree() -> void:
	HostColony.adopt_old_saves = false
	_unlock_world()   # lane sm2-lock
	ColonyView.SpaceView.settle()

func _process(delta: float) -> void:
	_now += delta
	_frame_ms = delta * 1000.0
	_worst_frame_ms = maxf(_worst_frame_ms, _frame_ms)
	if space_ui != null:
		var _p_view := Time.get_ticks_usec()
		space_ui.view.step(delta)   # SPACE: which planet I see, and where from while my hero is elsewhere
		prof["view"] = prof.get("view", 0) + Time.get_ticks_usec() - _p_view
	_send_move_intent()
	_update_left(delta)
	_send_attack_intent()
	# Title / game-over screen; lane landing-laws: the Landing laws card (only the landing tick runs before it).
	var card_up: bool = title.visible or (landing_laws != null and landing_laws.is_open())
	var frozen: bool = card_up or lost_alone()   # (in a shared world the day until his people land again runs on)
	var _p_sim := Time.get_ticks_usec()
	var alpha: float = net.alpha if net != null and net.ls.sim != null else (1.0 if frozen else sleep.advance(clock, delta))   # lane lockstep: turns run in net/session.gd; lane qol: asleep = the same ticks, faster
	prof["sim"] = prof.get("sim", 0) + Time.get_ticks_usec() - _p_sim
	var in_map: bool = map_view.visible
	if playing and not frozen and not sim.paused:
		_play_t += delta

	# Track an unwrapped x so the camera glides across the seam instead of jumping W tiles.
	# MP-VIEW: MY hero (pid 0 reads the compat fields, so one player is unchanged).
	var away := hero_away()   # SPACE: no hero of mine here: the camera is my own eye
	var hx: int = _eye_x()
	var d := Defs.wrap_delta_sub(hx, _seen_x)
	_ux += d
	_seen_x = hx
	laps = floori(float(_ux) / Defs.WORLD_W_SUB)
	var rx := float(_ux) - (0.0 if away else float(Defs.wrap_delta_sub(hx, MeView.prev_x(sim, me))) * (1.0 - alpha))
	var ry := float(_eye_y()) if away else lerpf(float(MeView.prev_y(sim, me)), float(MeView.hero_y(sim, me)), alpha)
	render_px = Vector2(rx / SUB_PER_PX, ry / SUB_PER_PX)   # (float32 only for the debug copy)
	var px := rx / SUB_PER_PX
	var py := ry / SUB_PER_PX
	var fcam = _free_cam()   # lane command / lane buildmode: the free camera (origin, chunks, cam_ux follow it)
	if fcam != null:
		var cp: Vector2 = fcam.camera_px(Vector2(px, py), delta); px = cp.x; py = cp.y
		if away:
			space_ui.view.follow(cp)
	elif landing_laws != null:   # lane land-card: the landed camp sits beside the docked Landing laws card (view only)
		var ls: Vector2 = landing_laws.camera_shift(delta, zoom, Vector2(px, py)); px += ls.x; py += ls.y
	var ride := Vector2.ZERO
	if space_ui != null and fcam == null:   # SPACE: along with a ship of mine that starts or lands (view only)
		ride = space_ui.view.ride(Vector2(px, py), delta)
		px += ride.x
		py += ride.y

	# Floating origin: keep node coordinates small (float32) however far the hero walks.
	if absf(px - chunks.origin_x) > ORIGIN_SHIFT_PX or absf(py - chunks.origin_y) > ORIGIN_SHIFT_PX:
		chunks.set_origin(snappedf(px, ChunkRenderer.CHUNK_PX), snappedf(py, ChunkRenderer.CHUNK_PX))
	var local := Vector2(px - chunks.origin_x, py - chunks.origin_y)
	camera.position = local
	var dark: bool = sleep.world_hidden()   # lane v021-qol2: fully asleep = an opaque dark: skip the world and HUD under it
	# lane v021-ownerflags: the frame the sleep ends, everything throttled (HUD 4 Hz, minimap) refreshes now, under one
	# more frame of the opaque dark (sleep.cover_wake_frame), so the first frame you see is the dawn, never the night.
	var woke: bool = _was_dark and not dark
	_was_dark = dark
	if woke:
		sleep.cover_wake_frame()
		_hud_timer = 0.0
		_minimap_t = 0.0
	var sky: bool = space_ui != null and space_ui.flight.covers()   # SPACE: the flight fills the window, nothing of the ground shows
	if sky != _was_sky:
		_was_sky = sky
		_hud_timer = 0.0
		_minimap_t = 0.0
	var world_on: bool = (not in_map or _world_under_map) and not title.visible and not dark and not sky   # lane qol: drawn under a sliding map
	world_root.visible = world_on
	if world_on:
		var vp := get_viewport().get_visible_rect().size / float(zoom)
		var _p_chunks := Time.get_ticks_usec()
		chunks.update_view(px, py, vp)
		prof["chunks"] = prof.get("chunks", 0) + Time.get_ticks_usec() - _p_chunks
		var _p_layers := Time.get_ticks_usec()
		civ_layer.update_view(px, py, vp, delta)   # lane civs
		border_layer.update_view(px, py, vp, delta)   # v0.2.3 outposts: borders (rebuilt only on change / camera)
		caravan_layer.update_view(px, py, vp, alpha)   # lane trade
		army_view.update_view(px, py, vp, alpha)   # lane army-view
		courier_layer.update_view(px, py, vp, alpha)   # lane letters
		world_fog.update_view(local, chunks.origin_x, chunks.origin_y, float(zoom), vp * float(zoom))   # lane world-fog
		prof["layers"] = prof.get("layers", 0) + Time.get_ticks_usec() - _p_layers
	colony_view.sim = sim
	colony_view.origin = Vector2(chunks.origin_x, chunks.origin_y)
	colony_view.cam_ux = px
	colony_view.alpha = alpha
	colony_view.hero_pos = local
	colony_view.hero_out = away
	if fcam != null:   # lane command / buildmode: the hero is drawn where it stands
		colony_view.hero_pos = fcam.hero_local(render_px)
	elif ride != Vector2.ZERO:
		colony_view.hero_pos = Vector2(colony_view.near_x(render_px.x), render_px.y) - colony_view.origin
	if _sent_move != Vector2i.ZERO:
		colony_view.hero_face = Vector2(_sent_move).normalized()
	if world_on:
		var _p_sprites := Time.get_ticks_usec()
		_fade_selection()
		colony_view.update_sprites(delta)
		if space_ui != null and (not uni.fleet.rows.is_empty() or space_ui.ships.due()):
			space_ui.ships.step(delta)   # SPACE: ships on the ground, coming down and going up
		prof["sprites"] = prof.get("sprites", 0) + Time.get_ticks_usec() - _p_sprites
	_update_ghost()
	_hold_place()
	_update_gather()
	_update_target()
	if world_on:
		colony_view.queue_redraw()
	elif not dark and not sky:
		var pan := Vector2.ZERO
		if not _modal():
			pan.x = int(_key(KEY_D) or _key(KEY_RIGHT)) - int(_key(KEY_A) or _key(KEY_LEFT))
			pan.y = int(_key(KEY_S) or _key(KEY_DOWN)) - int(_key(KEY_W) or _key(KEY_UP))
		map_view.pan(pan, delta)
		map_view.selected_id = selected_id
		map_view.army_keys = army_overlay != null and squad_chips != null and army_overlay.panel_on() and squad_chips.has_selection()
		map_view.update_frame(delta)
	var _p_night := Time.get_ticks_usec()
	night.update_frame(sim, self, delta, world_on)
	if world_on:
		colony_view.levels_view.feed_mask(night.mat, camera.position, zoom, get_viewport().get_visible_rect().size)
	prof["night"] = prof.get("night", 0) + Time.get_ticks_usec() - _p_night
	var show_hud: bool = not title.visible and not hud_hidden and not dark and not sky
	hud_colony.visible = show_hud
	hud_survival.visible = not title.visible and (not (hud_hidden or sky) or my_defeated()) and not dark
	hud.status_off("f1", hud_hidden)
	# F1 = clean screen: the economy window's big-news toast lives outside the HUD, hide it too (v0.2.0 QA).
	if hud_hidden and econ_screen != null and econ_screen.toast != null and econ_screen.toast.visible:
		econ_screen.toast.visible = false
	if squad_chips != null:
		squad_chips.shown = show_hud   # army-ui
	qol_wp.update(self)   # lane qol-wp
	target.visible = show_hud
	if _spots_due:
		_small_window_spots()   # phone-hud
	if minimap != null:
		# An open building panel takes the top-right corner (the minimap's spot) unless N asked for the minimap.
		_minimap_over_panel = _minimap_over_panel and hud_colony.panel.visible
		minimap.visible = show_hud and not in_map and prefs.minimap and (_minimap_over_panel or not hud_colony.panel.visible) \
			and not _minimap_squeezed_out and not _minimap_bar_out
		# Perf: the minimap re-records every mark in GDScript each time it processes (~0.8 ms on the laptop),
		# so it runs at MINIMAP_HZ instead of every frame (a 1 px mark step at 30 Hz is not visible).
		_minimap_t -= delta
		if _minimap_t <= 0.0:
			_minimap_t = 1.0 / MINIMAP_HZ
			minimap._process(delta)
		# v023-polish narrow window: at 320/393 (1x HUD) the top-right minimap sat on the resource bar; drop it
		# just under the bar when they meet. Desktop sizes never meet (the bar ends well left of it): unchanged.
		# (Only in a real window at least 320 wide: smaller ones are test windows and keep the old layout.)
		if minimap is Control and minimap.visible and get_viewport().get_visible_rect().size.x >= 320.0:
			var bar_r: Rect2 = hud_colony.top_rect()
			var mm_r: Rect2 = minimap.get_global_rect()
			if _minimap_bar_top < 0.0 and bar_r.size.x > 0.0 and mm_r.intersects(bar_r):
				var top: float = bar_r.end.y + 3.0
				if absf(minimap.offset_top - top) > 0.5:
					minimap.offset_top = top
					minimap.offset_bottom = top + mm_r.size.y
		_minimap_clear_dock()
	# The speed/toast badge: under the minimap (top right in the map: its help line sits bottom right), left of an open building panel.
	var badge_below: float = minimap.get_global_rect().end.y if minimap is Control and minimap.visible else -1.0
	if space_ui != null:   # SPACE: the planet button hangs under the minimap, the badge under the button
		var pe: float = space_ui.view.place_button(show_hud and not in_map)
		if pe != hud_colony.planet_end:
			hud_colony.planet_end = pe
			hud_colony._place_panel()
		badge_below = maxf(badge_below, hud_colony.planet_end)
	var badge_spot: Vector2 = hud_colony.status_spot()
	var badge_moved := badge_spot.x < 0.0 and _badge_at.x >= 0.0   # phone-hud: see _small_window_spots
	hud.set_status_right(_badge_at.x if badge_moved else hud_colony.badge_right())   # words-1222: left of a tall panel, never over its title
	hud.set_status_below(badge_spot.y if badge_spot.x >= 0.0 else (_badge_at.y if badge_moved else badge_below))
	hud.place_chips(badge_moved)
	hud.status_off("away", away_over_badge())

	if playing and not card_up and not bench_on and not lost_alone():   # v030-clicks 12: a lost host still autosaves his friends' world
		_autosave_t += delta
		if _autosave_t >= AUTOSAVE_SECONDS:
			autosave()

	_hud_timer -= delta
	if _hud_timer <= 0.0:
		_hud_timer = 0.25
		var _p_hud := Time.get_ticks_usec()
		_update_hud()
		prof["hud"] = prof.get("hud", 0) + Time.get_ticks_usec() - _p_hud

## A screen that takes the keyboard/mouse: pause menu, console, inventory, storage.
func _modal() -> bool:
	return (landing_laws != null and landing_laws.is_open()) or hud.menu_open() or console.is_open() or inventory.is_open() or storage_screen.is_open() or tech_screen.is_open() or econ_screen.is_open() or _wp_open() or trade_screen.is_open() or (helper != null and helper.is_open()) or (army_screen != null and army_screen.is_open()) or (letters_ui != null and letters_ui.is_open()) or (civ_desk != null and civ_desk.is_open()) or (space_ui != null and space_ui.is_open())   # mapfog, lane econui, lane trade, lane helper, army-ui, lane letters-ui

func _send_move_intent() -> void:
	var m := Vector2i.ZERO
	var g := "walk"
	var w := _key(KEY_W) or _key(KEY_UP)
	if w and not _w_down:                       # a fresh W press: double tap = sprint until W is let go
		_sprint_latched = _now - _w_tap_t <= SPRINT_TAP_S
		_w_tap_t = _now
	if not w:
		_sprint_latched = false
	_w_down = w
	if move_override == null and hero_away():   # SPACE: the keys move my eye (game/planet_view.gd)
		_sent_move = Vector2i.ZERO
		return
	if move_override != null:
		m = move_override
	elif _free_cam() != null:   # lane command / buildmode: the hero stands while the camera is free
		pass
	elif not (_modal() or map_view.visible or title.visible):
		m.x = int(_key(KEY_D) or _key(KEY_RIGHT)) - int(_key(KEY_A) or _key(KEY_LEFT))
		m.y = int(_key(KEY_S) or _key(KEY_DOWN)) - int(w)
		if _key(KEY_SHIFT):
			g = "sneak"
		elif m != Vector2i.ZERO and (_key(KEY_CTRL) or _sprint_latched):
			g = "sprint"
		if m == Vector2i.ZERO:
			m = _chase_step()
	gait = g
	if m != _sent_move or g != _sent_gait:
		_sent_move = m
		_sent_gait = g
		var c: Dictionary = Commands.move(sim.tick, m.x, m.y)
		c["gait"] = g                           # sim reads it once lane/stage2 lands sprint/sneak (ignored before)
		_enq(c)

## v023-rclick: holding left on a creature chases it (the usual action-RPG / RTS hold-attack): with no movement
## key down, the hero steps toward the creature he clicked until it is inside his swing reach, then stands and
## swings. Sent as the same move command WASD sends (one per change, through the command queue), so it is
## deterministic and lockstep-safe and needs no sim change. A key always wins; the chase ends on release, when the
## creature dies or is gone, when the hero is down, or once it is more than CHASE_MAX_TILES away (it got away).
## r(polish2 49494338300) 1920: a fleeing grazer left the 1.5-tile reach a few ticks after each QA /tp and the
## hero stood still swinging at air (the swing's cooldown runs even on a miss), hp 20 -> 20 in 8 s.
const CHASE_MAX_TILES := 12

func _chase_step() -> Vector2i:
	if not (_left_held and _left_mode == "attack") or _attack_click_id == 0 or MeView.hero_down(sim, me) > 0:
		return Vector2i.ZERO
	var c = sim.creatures.by_id(_attack_click_id)
	if c == null:
		return Vector2i.ZERO
	var dx: int = Defs.wrap_delta_sub(int(c.x), MeView.hero_x(sim, me))
	var dy: int = int(c.y) - MeView.hero_y(sim, me)
	var d: int = maxi(absi(dx), absi(dy))     # Creatures.in_reach's metric (Chebyshev, SUB)
	if d > CHASE_MAX_TILES * Defs.SUB:
		return Vector2i.ZERO
	var near: int = Defs.HERO_ATTACK_REACH - Defs.SUB / 2   # close in half a tile inside reach (it keeps moving)
	if d <= near:
		return Vector2i.ZERO
	var dead: int = Defs.SUB / 4                  # no zig-zag on an axis that is already lined up
	return Vector2i(signi(dx) if absi(dx) > dead else 0, signi(dy) if absi(dy) > dead else 0)

## Hold left: on a creature = attack it, on your building = take it down, else swing at the nearest.
func _send_attack_intent() -> void:
	if hero_away():
		_sent_attack = [false, 0]
		return
	var on := false
	var id := 0
	if not map_view.visible and not title.visible and not _modal() and _left_held:
		if _left_mode == "attack":
			on = true
			id = _attack_click_id
		elif _left_mode == "swing":
			on = true
	if not (_left_held and _left_mode == "attack"):
		_attack_click_id = 0
	if on != _sent_attack[0] or id != _sent_attack[1]:
		_sent_attack = [on, id]
		_enq(Commands.attack(sim.tick, on, id))

## lane buildmode: the mode whose free camera drives the view (command mode or Build mode), or null.
func _free_cam():
	if command != null and command.steering():
		return command
	if build_mode != null and build_mode.steering():
		return build_mode
	return null

func _key(k: Key) -> bool:
	return bool(_held.get(k, false))

## Every key and mouse button state is tracked from events (so focus changes and tests behave the same).
func _input(e: InputEvent) -> void:
	if Settings.is_fullscreen_key(e):   # v021-simp-title: F11 / Alt+Enter, on the title and in game
		settings.toggle_fullscreen()
		get_viewport().set_input_as_handled()
		return
	if e is InputEventKey and not e.echo:
		_held[e.physical_keycode] = e.pressed
	elif e is InputEventMouseButton and not e.pressed:
		if e.button_index == MOUSE_BUTTON_LEFT:
			_left_released()
	# v021-check: Esc with a tooltip showing over the storage screen or a space screen. Godot's GUI pass hides the tooltip and eats the
	# key, so _unhandled_input never saw it and "Esc to close" took two presses. Drop the tooltip and run the normal
	# Esc here, before the GUI pass (same order as _screen_key: escape() decides what closes).
	if e is InputEventKey and e.pressed and not e.echo and e.physical_keycode == KEY_ESCAPE and not title.visible \
			and ((storage_screen != null and storage_screen.is_open() and storage_screen.drop_tooltip()) \
			or (space_ui != null and space_ui.drop_tooltip())):
		escape()
		get_viewport().set_input_as_handled()

func _notification(what: int) -> void:
	if server != null:   # lane server-mode: game/server_main.gd saves on a close request itself
		return
	if what == NOTIFICATION_APPLICATION_FOCUS_OUT:
		_held.clear()
		_left_released()
	elif what == NOTIFICATION_WM_CLOSE_REQUEST and playing and not bench_on and sim != null and not lost_alone():
		autosave()
	if what == NOTIFICATION_WM_CLOSE_REQUEST:
		_leave_on_close()   # lane sm2-lock

func _unhandled_input(e: InputEvent) -> void:
	if title.visible:
		if e is InputEventKey and e.pressed and e.physical_keycode == KEY_ESCAPE:
			title.back()
			get_viewport().set_input_as_handled()
		return
	if e is InputEventKey and e.pressed and not e.echo:
		if _screen_key(e):
			get_viewport().set_input_as_handled()
		return
	if _modal():
		return
	if map_view.visible and (e is InputEventMouseButton or e is InputEventMouseMotion):
		_map_input(e)
		return
	if army_overlay != null and army_overlay.world_input(e):   # army-ui: squad orders / army placement (before the modes)
		get_viewport().set_input_as_handled()
		return
	if command != null and command.handle_input(e):   # lane command: every click / wheel while on
		get_viewport().set_input_as_handled()
		return
	if build_mode != null and build_mode.handle_input(e):   # lane buildmode: place / pan / zoom while on
		get_viewport().set_input_as_handled()
		return
	if selection != null and not _hand_click(e) and selection.handle_input(e):   # lane orders: select / order (false = as before)
		get_viewport().set_input_as_handled()
		return
	if e is InputEventMouseButton and e.pressed:
		match e.button_index:
			MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN:
				var up: bool = e.button_index == MOUSE_BUTTON_WHEEL_UP
				if e.ctrl_pressed or _key(KEY_CTRL):
					step_zoom(up)
				else:
					cycle_hand(-1 if up else 1)   # lane qol: swaps hand and off-hand while a building is in hand
			MOUSE_BUTTON_LEFT:
				_left_press(e.position)
			MOUSE_BUTTON_RIGHT:
				_right_press(e.position)
		get_viewport().set_input_as_handled()
	elif e is InputEventMouseButton:
		if e.button_index == MOUSE_BUTTON_LEFT:
			_left_released()

## simp-a: a left press with a building in hand places it, so the colonist picker / box select never takes it.
func _hand_click(e: InputEvent) -> bool:
	return build_kind != "" and e is InputEventMouseButton and e.pressed and e.button_index == MOUSE_BUTTON_LEFT \
			and not (e.shift_pressed or _key(KEY_SHIFT))

## Keyboard (pressed, not echo). Returns true if it was used.
func _screen_key(e: InputEventKey) -> bool:
	var k: Key = e.physical_keycode
	if k == KEY_ESCAPE:
		escape()
		return true
	if landing_laws != null and landing_laws.is_open():   # lane landing-laws: the card swallows every key
		return landing_laws.key(k)
	if _wp_open():   # mapfog: the waypoint dialog swallows keys (Enter saves)
		return wp_dialog.key(k)
	if letters_ui != null and letters_ui.is_open():   # lane letters-ui: the mailbox / write dialog swallow keys (L closes the mailbox)
		return letters_ui.key(k)
	if civ_desk != null and civ_desk.is_open():   # civs-c2: L closes it, other keys do nothing
		if k == KEY_L:
			civ_desk.close()
		return true
	# While a screen is open only its own toggle key (and Esc) does anything.
	if console.is_open():
		return false
	if k >= KEY_1 and k <= KEY_9 and _army_ui_digit(k - KEY_1 + 1, e.shift_pressed):   # army-ui: 1-9 = squads on the map
		return true
	if map_view.visible and not hud.menu_open() and not _modal() and army_overlay != null and army_overlay.map_key(e):   # army-ui: map-command keys
		return true
	# Menu bar: 1-9 open/close the 9 menus from anywhere but the console (above) and the pause menu.
	if k >= KEY_1 and k <= KEY_9 and not hud.menu_open():
		press_menu(k - KEY_1)
		return true
	if inventory.is_open():
		if k == KEY_E:
			inventory.close()
			return true
		return false
	if storage_screen.is_open():
		if k == KEY_E:
			storage_screen.close()
			return true
		return false
	if tech_screen.is_open():
		if k == KEY_R:
			tech_screen.close()
			return true
		return false
	if hud.menu_open() or econ_screen.is_open():
		return false
	if command != null and command.handle_key(e):   # lane command: Z X F K area tools while on
		return true
	if build_mode != null and build_mode.handle_key(e):   # lane buildmode: Del cancels a site, R (hand) can't rotate
		return true
	match k:
		KEY_Q: stow_hand()                          # empty the hand (lane qol: the building goes to the off-hand)
		KEY_Z:                                      # lane qol: sleep (night, everyone sheltered)
			if not hero_far() and not sleep.request():   # lane sun-l2: single player only; a shared world says why (game/sleep.gd)
				return false
		KEY_F: swap_hand()                          # lane qol: swap hand and off-hand (Minecraft's F; command mode's F = Gather, handled above)
		KEY_E: open_picker()   # lane buildmode: E = the full Build picker for the hand (1 = Build mode)
		KEY_P:
			if map_view.visible:
				map_view.toggle_power_overlay()       # stage 3: the map's power overlay (P outside the map pauses)
			else:
				var on: bool = not _pause_target()
				_enq(Commands.set_paused(sim.tick, on))
				_pend_note("pause", 0, int(on))   # MP-VIEW: a WORLD request in multiplayer (the session routes it)
				ui_sound("ui_pause")
		KEY_R: press_menu(menus.slot_of("tech"))
		KEY_MINUS, KEY_KP_SUBTRACT: change_speed(-1)
		KEY_EQUAL, KEY_KP_ADD: change_speed(1)
		KEY_F1: hud_hidden = not hud_hidden
		KEY_F2: take_screenshot()
		KEY_F3: hud.debug_label.visible = not hud.debug_label.visible
		KEY_F5: cycle_zoom()
		KEY_M: press_menu(menus.slot_of("map"))      # old shortcuts = the same menus as 3 / 4 (one menu at a time)
		KEY_N: toggle_minimap()
		KEY_O: toggle_owners()   # v021-ownerflags: the Owners view (every building's owner flag; off by default)
		KEY_B: open_waypoint_here()   # mapfog
		KEY_L:                        # lane letters-ui: the mailbox (multiplayer only; never while typing in a field)
			if net == null and not LettersView.typing(get_viewport()):   # civs-c2: single player: the civilizations
				open_diplomacy()
				return true
			if net == null or letters_ui == null or not letters_ui.is_on() or LettersView.typing(get_viewport()):
				return false
			letters_ui.toggle_mailbox()
		KEY_TAB:   # multiplayer: show the list until release, leave People alone. Single player: toggle People now.
			if hud.tab_list == null or not hud.tab_list.tab_down():
				press_menu(menus.slot_of("people"))
		KEY_V: press_menu(menus.slot_of("command"))   # lane command: command mode (= menu slot 2)
		KEY_G: press_menu(menus.slot_of("economy"))   # lane econui: economy window (= menu slot 6; locked before the charter)
		KEY_T: open_console("")
		KEY_SLASH, KEY_KP_DIVIDE: open_console("/")
		KEY_C:
			if not map_view.visible or my_colony() == null:
				return false
			map_view.center_on(my_colony().home.x + 0.5, my_colony().home.y + 0.5)
		KEY_H:
			if not map_view.visible:
				return false
			var mc := map_centre()
			map_view.center_on(mc.x, mc.y)
		_:
			return false
	return true

## Esc: close the top-most thing (console, inventory, storage, overview, menu, building panel, map), else open the pause menu.
func escape() -> void:
	if landing_laws != null and landing_laws.is_open():   # lane landing-laws: Esc = Balanced (the defaults, nothing sent)
		landing_laws.close()
	elif _wp_open():   # mapfog
		wp_dialog.close()
	elif letters_ui != null and letters_ui.is_open():   # lane letters-ui
		letters_ui.escape()
	elif civ_desk != null and civ_desk.is_open():   # civs-c2
		civ_desk.escape()
	elif console.is_open():
		console.close()
	elif menu_bar != null and menu_bar.more_open():
		menu_bar.close_more()
	elif inventory.is_open():
		inventory.close()
	elif space_ui != null and space_ui.escape():
		pass
	elif storage_screen.is_open():
		storage_screen.close()
	elif tech_screen.is_open():
		tech_screen.close()
	elif overview.is_open():
		overview.close()
	elif econ_screen.is_open():
		econ_screen.close()
	elif trade_screen.is_open():   # lane trade
		trade_screen.close()
	elif _army_ui_escape():   # army-ui: Army screen > placement tool > order drag > squad selection
		pass
	elif cit_ui != null and cit_ui.escape():   # lane cit-ui
		pass
	elif hud.menu_open():
		if hud.back():
			close_menu()
	elif selected_id != 0:
		deselect()
	elif map_view.visible:
		close_map()
	elif command != null and command.escape():   # lane command: menu > tool / drag > leave
		pass
	elif build_mode != null and build_mode.escape():   # lane buildmode: drag > hand > leave
		pass
	elif selection != null and selection.close_menu():   # an open area menu shuts before the hand drops
		pass
	elif build_kind != "":   # simp-a one place rule: Esc drops the building in hand (to the off-hand), as right-click does
		stow_hand()
	elif selection != null and selection.escape():   # lane orders: Stop the selected + clear
		pass
	elif hud_survival.away_card.close():   # v0.3.1 away: "While you were away" closes before the pause menu opens
		pass
	elif hud_survival.close_help():   # helpfix: the controls card closes before the pause menu opens
		pass
	else:
		open_menu()

func open_menu() -> void:
	_release_hands()
	if not _pause_target() and net == null:   # lane lockstep: the menu never pauses a shared world
		_enq(Commands.set_paused(sim.tick, true))
		_menu_paused = true
	hud.open_menu(planet_name)

func close_menu() -> void:
	hud.close_menu()
	if _menu_paused:
		_enq(Commands.set_paused(sim.tick, false))
		_menu_paused = false

func _release_hands() -> void:
	_left_released()

## Pause state after any still-queued pause commands land (so double-taps toggle correctly).
func _pause_target() -> bool:
	if sim.net_out != null:                     # MP-VIEW: multiplayer: my commands wait in the session, not in _queue
		return _pend_value("pause", 0, int(uni.paused)) != 0
	var p: bool = uni.paused
	for c in uni.home._queue:                   # SPACE: pause and speed are always home's
		if c.get("type") == "pause":
			p = c.get("on")
	return p

func change_speed(d: int) -> void:
	var s: int = uni.speed
	if sim.net_out != null:                     # MP-VIEW: the local pending mirror (see _pend)
		s = _pend_value("speed", 0, s)
	else:
		for c in uni.home._queue:
			if c.get("type") == "speed":
				s = int(c.get("value"))
	_enq(Commands.set_speed(sim.tick, clampi(s + d, 1, 3)))
	_pend_note("speed", 0, clampi(s + d, 1, 3))
	ui_sound("ui_speed" if clampi(s + d, 1, 3) != s else "ui_deny")

## MP-VIEW: the local pending mirror. In multiplayer Sim.enqueue hands a command to the session (net_out); it comes
## back agreed INPUT_DELAY turns later (a guest's pause / speed-up as the host's grant of a WORLD request), so it never
## sits in sim._queue for the view to peek at. The commands I sent that stack (pause, speed, crew counts) are noted
## here as [type, id, value, msec]: double-taps and rapid + / - stack on them as they do on _queue in single player.
## An entry goes once the agreed value equals the last value I asked for (landed, or cancelled out), or after PEND_MS
## (refused, or clamped by the sim). Single player (no net_out) never notes anything.
const PEND_MS := 2000
var _pend: Array = []

func _pend_note(ty: String, id: int, v: int) -> void:
	if sim != null and sim.net_out != null:
		_pend.append([ty, id, v, Time.get_ticks_msec()])

## The value `ty` (for id) will have once my pending commands land; `now` = the agreed value.
func _pend_value(ty: String, id: int, now: int) -> int:
	var t := Time.get_ticks_msec()
	while not _pend.is_empty() and t - int(_pend[0][3]) > PEND_MS:   # (noted in time order: the oldest go first)
		_pend.pop_front()
	var last := -1
	for i in range(_pend.size() - 1, -1, -1):
		if _pend[i][0] == ty and int(_pend[i][1]) == id:
			last = i
			break
	if last < 0:
		return now
	var v := int(_pend[last][2])
	if v == now:                                # landed (or my taps cancelled out): nothing of `ty` is pending
		for i in range(_pend.size() - 1, -1, -1):
			if _pend[i][0] == ty and int(_pend[i][1]) == id:
				_pend.remove_at(i)
	return v

func _enqueue_ui_command(cmd: Dictionary) -> void:
	if String(cmd.get("type", "")) == "cheat" and String(cmd.get("name", "")) == "citizens" and prefs != null:
		prefs.citizens = String(cmd.get("args", ["on"])[0]) == "on"   # lane cit-bal: /citizens on|off is the saved setting
		prefs.save_cfg()
	if String(cmd.get("type", "")) == "cheat" and String(cmd.get("name", "")) == "jobs" and prefs != null:
		prefs.jobs = String(cmd.get("args", ["on"])[0]) == "on"   # lane v021-J2: /jobs on|off, the saved setting only
		prefs.save_cfg()
		hud.toast("Wage jobs: %s for new worlds and loads" % ("on" if prefs.jobs else "off"))
		return                 # a setting, never a sim command (lockstep)
	_enq(cmd)

# --- Hand + menu bar (lane menubar) ------------------------------------------------------------

## What the menu bar's hint bubble goes above: Health, Pack, and over them the breath bar and the knock-out line.
func _hint_clear() -> Array:
	var out: Array = []
	for c: Control in [hud_survival.hp_bar, hud_colony.pack_box, hud_survival.breath_bar, hud_survival.ko_label]:
		if c.is_visible_in_tree():
			out.append(c.get_global_rect())
	return out

## The 9 fixed menus (Owen 12-05): 1 Build, 2 Command mode, 3 Map, 4 People, 5 Tech, 6 Economy, 7 Trade, 8 Army,
## 9 More. Lanes not merged yet plug in through MenuRegistry.member_entry (locked "Coming soon" until main has
## the member); a new screen registers itself: menus.register(id, {...}).
func _setup_menus() -> void:
	menu_bar = hud_colony.menu_bar
	menus = MenuRegistry.new()
	menus.sandbox = func(): return sim != null and my_colony() != null and my_colony().sandbox   # lane sandbox: nothing locked
	# lane buildmode: slot 1 = Build mode (free camera + docked picker); it also counts as open while E's full picker is up
	menus.register("build", {"open": build_mode.enter, "close": close_build,
		"is_open": func(): return build_mode.is_active() or inventory.is_open()})
	menus.register("command", {"open": open_command, "close": command.leave, "is_open": command.is_active})   # slot 2 = command mode (V too)
	menus.register("map", {"open": open_map, "close": close_map, "is_open": func(): return map_view.visible})
	menus.register("people", {"open": func(): overview.open(sim), "close": overview.close, "is_open": overview.is_open})
	menus.register("tech", {"open": open_tech, "close": tech_screen.close, "is_open": tech_screen.is_open})
	# lane econui: slot 6 = the economy window (G too). Lock rule lives HERE: open once the colony is chartered
	# (stage 4 Town Hall). The sandbox lane overrides locks for sandbox worlds through the registry.
	menus.register("economy", {"open": open_econ, "close": econ_screen.close,
		"is_open": econ_screen.is_open, "unlocked": econ_chartered, "hint": MenuRegistry.HINT_ECONOMY})
	menus.register("trade", MenuRegistry.member_entry(self, "trade_screen", MenuRegistry.HINT_TRADE, func(): return sim))
	menus.register("army", MenuRegistry.member_entry(self, "army_screen", MenuRegistry.HINT_ARMY, func(): return sim))
	menus.register("more", {"open": menu_bar.open_more, "close": menu_bar.close_more, "is_open": menu_bar.more_open})
	menu_bar.setup(menus, hud_colony.root)
	menu_bar.hint_clear = _hint_clear
	menu_bar.slot_pressed.connect(press_menu)
	menu_bar.recent_pressed.connect(func(_k: String): swap_hand())   # lane qol: a click on the off-hand slot swaps
	menu_bar.more_pressed.connect(_more_action)

## Key i + 1 or a click on menu slot i: opens it (closing any other menu), the same again closes it; a locked
## slot shows what unlocks it. Menu keys never touch the colonist selection.
func press_menu(i: int) -> void:
	_release_hands()
	if i != menus.slot_of("more"):
		hud_survival.close_help()               # helpfix: a menu-bar key closes the controls card (More holds its toggle)
	if storage_screen.is_open():
		storage_screen.close()                  # not a bar menu: a menu key replaces it
	space_ui.close()
	var r: String = menus.press(i)
	if r == "locked" or r == "building":       # lane sandbox: "building" = unlocked, screen not in the game yet
		menu_bar.show_hint(i)
		ui_sound("ui_deny")                     # lane prewarm: a refused key is heard, not only seen
	elif r == "opened" or r == "ran":
		menu_bar.flash_name(i)                  # integ4: the menu's name over its slot (icons alone read poorly at 720p)
	menu_bar.sync_open()

## More (slot 9): Options, Save, Controls, Console, Overview.
func _more_action(a: String) -> void:
	match a:
		"options":
			open_menu()
			hud.open_options()
		"save":
			var err := save_world()
			hud.toast("Saved" if err == "" else "Save failed: " + err)
		"help":
			hud_survival.toggle_help()   # helpfix: stays until closed; Controls again closes it
		"console":
			open_console("")
		"overview":
			# QA 12-10: the colony overview itself. With citizens on, slot 4 (and Tab in single player only; in
			# multiplayer Tab is the hold-to-show players list) is the People screen, so going
			# through press_menu("people") opened People under this row's name.
			if not overview.is_open():
				_release_hands()
				hud_survival.close_help()
				if storage_screen.is_open():
					storage_screen.close()
				menus.close_all()
				overview.open(sim)
				menu_bar.sync_open()

## Hold `kind` ("" = empty hand). Lane qol (off-hand, Minecraft-like): remember = a pick (Build picker, a new
## building): the building held before goes to the one off-hand slot (`recent`); the wheel / F / a click on the slot
## swap hand and off-hand instead (swap_hand). Holding a building leaves command mode (lane orders; simp-a: left-click places).
## lv (v0.2.4 wire): the level to hold it at (the Build dock's level strip); -1 = the kind's base, -2 = the level last
## picked for that kind (its base when none). Normalised by Levels.place_as (house L2 = the Stone house, no "lv").
func set_hand(kind: String, remember := true, lv := -2) -> void:
	if Contract.is_defence(kind):        # lane v021-simp-build: a Defence pick (Build dock / E picker) is never held; it
		_army_ui_place(kind)             # starts the Army -> Defences placement tool (same commands, lockstep-safe)
		return
	var prev := build_kind
	build_kind = kind if Contract.is_buildable(kind) else ""
	build_lv = -1
	if build_kind != "":
		var want: int = lv if lv != -2 else int(_hand_lv.get(build_kind, -1))
		if want >= 0:
			var pa := Levels.place_as(build_kind, want)
			if pa.size() == 2 and Contract.is_buildable(String(pa[0])):
				build_kind = String(pa[0])
				build_lv = int(pa[1])
		if lv != -2:
			_hand_lv[build_kind] = build_lv
		if remember and prev != "" and prev != build_kind:
			recent = [prev]
		if selection != null:
			selection.clear()
	else:
		end_build()
	_sync_hand()

## Lane qol: F / the wheel / a click on the off-hand slot: the building in hand and the off-hand trade places
## (either may be empty; both empty = nothing).
func swap_hand() -> void:
	var off: String = String(recent[0]) if not recent.is_empty() else ""
	if build_kind == "" and off == "":
		return
	recent = [build_kind] if build_kind != "" else []
	set_hand(off, false)

## Lane qol: Q empties the hand; the building goes to the off-hand so a swap brings it back.
func stow_hand() -> void:
	if build_kind != "":
		recent = [build_kind]
		ui_sound("ui_click", STOW_DB)   # lane prewarm / mp-ux: a soft click as it goes to the off-hand (an empty hand stays silent)
	set_hand("", false)

func _sync_hand() -> void:
	hud_colony.set_hand(build_kind, recent, build_lv, int(_hand_lv.get(String(recent[0]), -1)) if not recent.is_empty() else -1)
	if inventory != null:
		inventory.hand = build_kind
		inventory.recent = recent
	if build_mode != null:
		build_mode.sync_hand()   # lane buildmode: the docked picker frames the building in hand

## Wheel (either way) while a building is in hand: swap hand and off-hand (lane qol). Nothing with an empty hand.
func cycle_hand(_d: int) -> void:
	if build_kind == "":
		return
	swap_hand()

## A building clicked in the Build picker: hold it, close the picker.
func _on_picked(kind: String) -> void:
	inventory.close()
	set_hand(kind)

## meta.json -> the off-hand: "recent" (menu bar lane: up to 9, newest first; lane qol: 1), else an old save's 9-slot
## "hotbar" (its selected slot first, then slot order). Unknown / duplicate ids and `hand` (the building in hand:
## old saves kept it at the front) dropped, <= RECENT_MAX.
static func recent_from_meta(meta: Dictionary, hand := "") -> Array:
	var src: Array = []
	if meta.get("recent") is Array:
		src = meta.recent
	elif meta.get("hotbar") is Array:
		var hb: Array = meta.hotbar
		var sel := int(meta.get("slot", 0))
		if sel >= 0 and sel < hb.size():
			src.append(hb[sel])
		src.append_array(hb)
	var out: Array = []
	for v in src:
		var id := String(v) if v is String else ""
		if Contract.is_buildable(id) and id != hand and not out.has(id) and out.size() < RECENT_MAX:
			out.append(id)
	return out

# --- Screens ----------------------------------------------------------------------------

## Build picker (menu slot 1, E): the catalog; a click holds the building (_on_picked).
func open_build() -> void:
	_release_hands()
	_sync_hand()
	inventory.open(sim)

## lane buildmode: E = the full Build picker (catalog, stock, pack) for the hand. Over Build mode it opens on top of
## the mode (a pick closes it, the mode stays); elsewhere it replaces any open menu like a menu-bar key.
func open_picker() -> void:
	_release_hands()
	hud_survival.close_help()
	space_ui.close()
	if storage_screen.is_open():
		storage_screen.close()
	if not build_mode.is_active():
		menus.close_all()
	open_build()
	menu_bar.sync_open()

## lane buildmode: menu slot 1 closes Build mode and E's picker.
func close_build() -> void:
	inventory.close()
	build_mode.leave()

## lane buildmode: command mode takes over a Build-mode camera still gliding home (one free camera at a time).
func open_command() -> void:
	if build_mode.steering():
		build_mode.leave(true)
	command.enter()

## R: the research tree (modal like the inventory: the sim keeps running; R or Esc closes it).
func open_econ() -> void:
	_release_hands()
	econ_screen.open(sim)

## Menu slot 6's lock rule: the colony has a chartered economy (colony.econ from the econ core, stage 4).
func econ_chartered() -> bool:
	var c = my_colony() if sim != null else null   # MP-VIEW: my colony's charter
	if c == null or not "econ" in c or c.econ == null:
		return false
	return bool(c.econ.chartered())

func open_tech() -> void:
	_release_hands()
	tech_screen.open(sim)

func open_storage(id: int) -> void:
	_release_hands()
	deselect()
	storage_screen.open(sim, id)

## v030-clicks 1: the storage screen's "Upgrade..." / "Building": a storage opens its goods, so this is the way to its panel.
func _storage_to_panel(id: int) -> void:
	storage_screen.close()
	if my_building(id) != null:
		select_building(id)

func toggle_overview() -> void:
	if overview.is_open():
		overview.close()
	else:
		overview.open(sim)

func open_console(prefix: String) -> void:
	_release_hands()
	console.seed_value = sim.seed
	console.open(prefix)

## v023-polish2 narrow window: at 320 the Build mode picker column (left, ~150 px) ran under the top-right minimap
## (208 px wide from x 104), covering the right edge of the build list. While the picker is open and the two meet,
## the minimap's left edge moves right to clear the column (narrower map, same scale and top-right corner); under
## MINIMAP_SQUEEZE_MIN px wide it hides until the picker closes. Only windows under 700 px wide: at 1280 / 1920 the
## column ends far left of the minimap, and this never touches their layout. Leaving Build mode restores the width.
const MINIMAP_SQUEEZE_MIN := 96.0
const MINIMAP_SQUEEZE_MAX_W := 700.0
var _minimap_squeezed_out := false   # the picker left too little room: the minimap is hidden while it stays open

func _minimap_clear_dock() -> void:
	if not (minimap is Control) or not minimap.has_method("tile_pos_to_screen"):   # the map lane's minimap.gd (SIZE, MARGIN, scale_f)
		return
	var vw: float = get_viewport().get_visible_rect().size.x
	var sf: float = float(minimap.get("scale_f")) if minimap.get("scale_f") != null else 1.0
	var full_left: float = -(minimap.SIZE.x + minimap.MARGIN) * sf      # the minimap's own _layout() left offset
	var want_left := full_left
	var out := false
	var dock = build_mode.get("dock") if build_mode != null else null
	if vw >= 320.0 and vw < MINIMAP_SQUEEZE_MAX_W and build_mode.is_active() and dock is Control and dock.is_visible_in_tree():
		var d_r: Rect2 = dock.get_global_rect()
		var right: float = vw + minimap.offset_right                     # the minimap's right edge (screen px)
		var mm_full := Rect2(vw + full_left, minimap.get_global_rect().position.y, right - (vw + full_left),
			minimap.get_global_rect().size.y)
		if d_r.size.x > 0.0 and mm_full.intersects(d_r):
			var gap: float = 6.0 * sf
			var left_px: float = d_r.end.x + gap
			if right - left_px < MINIMAP_SQUEEZE_MIN:
				out = true
			else:
				want_left = left_px - vw
	_minimap_squeezed_out = out
	if absf(minimap.offset_left - want_left) > 0.5:
		minimap.offset_left = want_left

## phone-hud: in a phone's window the minimap lay over the crew bar and its row of zones (Workshops, Farms and Clear could
## not be tapped at 320x568, nor Zones and Erase at 568x320), and the PAUSED / Zoom line under the map lay over the
## squads' Hold / Stop / Retreat. While the bar is up the map steps below it, or hides when there is no room (the menu
## bar's Map still opens the big one); the line moves to the first free place. Worked out when one of these moves (the
## signals in _watch_small_window), never each frame; wider windows return at once and keep their layout.
var _minimap_bar_top := -1.0             # the map's top under the crew bar, -1 = its own place
var _minimap_bar_out := false            # no room under the bar: hidden while the bar is up
var _badge_at := Vector2(-1.0, -1.0)     # the PAUSED line's right edge and top, -1 = its own place
var _spots_due := false

func _watch_small_window() -> void:
	get_viewport().size_changed.connect(_small_window_moved)
	command.ui.visibility_changed.connect(_small_window_moved)
	squad_chips._row.sort_children.connect(_small_window_moved)
	for c in [command.card, command.zone_card, squad_chips._row, hud_colony.panel, hud_colony._res_bar, hud_survival._card, hud_survival.banner]:
		if c is Control:
			c.item_rect_changed.connect(_small_window_moved)
			c.visibility_changed.connect(_small_window_moved)
	if minimap is Control:
		minimap.visibility_changed.connect(_small_window_moved)

func _small_window_moved() -> void:
	_spots_due = true                    # worked out once, in the next _process

func _small_window_spots() -> void:
	_spots_due = false
	if not (minimap is Control) or not minimap.has_method("tile_pos_to_screen"):
		return
	var view: Vector2 = get_viewport().get_visible_rect().size
	var was := _minimap_bar_top
	_minimap_bar_top = -1.0
	_minimap_bar_out = false
	_badge_at = Vector2(-1.0, -1.0)
	if not command.small_window(view.x):
		if was >= 0.0:
			minimap._layout()
		return
	var k := float(GTheme.scale_for(view))
	var tools := Rect2()
	if command.active and command.card.is_visible_in_tree():
		tools = command.tools_rect()
	var strips: Array = squad_chips.strip_rects()
	var low: Array = hud_colony.bottom_rects() + [hud_colony.menu_bar_rect()] + strips
	# The map's own place (minimap._layout, dropped under the resource bar as in _process).
	var sf: float = minimap.scale_f
	var mm := Rect2(view.x - (minimap.SIZE.x + minimap.MARGIN) * sf, minimap.TOP_OFFSET * sf, minimap.SIZE.x * sf, minimap.SIZE.y * sf)
	var bar_r: Rect2 = hud_colony.top_rect()
	if bar_r.has_area() and mm.intersects(bar_r):
		mm.position.y = bar_r.end.y + 3.0
	if tools.has_area() and mm.grow(2.0 * k).intersects(tools):
		mm.position.y = tools.end.y + 3.0 * k
		_minimap_bar_top = mm.position.y
		_minimap_bar_out = mm.end.y > view.y or low.any(func(r: Rect2) -> bool: return r.has_area() and r.intersects(mm))
	if was >= 0.0 or _minimap_bar_top >= 0.0:
		minimap.offset_top = mm.position.y
		minimap.offset_bottom = mm.end.y
	# The PAUSED / Zoom line: its own place is under the map, or the top corner without one.
	var shown: bool = minimap.visible and not _minimap_bar_out
	var sz: Vector2 = hud_colony.badge_rect().size
	var right := view.x - 4.0 * k
	var here := Rect2(Vector2(right - sz.x, minimap.get_global_rect().end.y if shown else k), sz)
	if not (strips + [tools]).any(func(r: Rect2) -> bool: return r.has_area() and r.intersects(here)):
		return
	var hit: Array = low + [tools, bar_r]
	for c in [hud_survival._card, hud_survival.banner, hud_colony.panel]:
		if c is Control and c.is_visible_in_tree():
			hit.append(c.get_global_rect())
	var goals = get_node_or_null(^"GoalCards")
	if goals != null:
		hit.append(goals.placed)
	var spots: Array = [Vector2(right, tools.end.y), Vector2(right, bar_r.end.y)]
	if shown:
		var m: Rect2 = minimap.get_global_rect()
		hit.append(m)
		spots.push_front(Vector2(m.position.x - 4.0 * k, m.position.y))
		var down := m.position.y + sz.y      # else further down the map's left side
		while sz.y > 0.0 and down + sz.y <= m.end.y:
			spots.append(Vector2(m.position.x - 4.0 * k, down))
			down += sz.y
	for s: Vector2 in spots:
		var r := Rect2(Vector2(s.x - sz.x, s.y), sz)
		if r.position.x >= 0.0 and r.end.y <= view.y and not hit.any(func(o: Rect2) -> bool: return o.has_area() and o.intersects(r)):
			_badge_at = s
			return

func toggle_minimap() -> void:
	if minimap == null:
		hud.toast("No minimap yet")
		ui_sound("ui_deny")   # lane prewarm
		return
	var on: bool = not minimap.visible if hud_colony.panel.visible else not prefs.minimap
	_minimap_over_panel = on and hud_colony.panel.visible
	prefs.minimap = on
	prefs.save_cfg()

func take_screenshot() -> String:
	shots_requested += 1
	last_screenshot = ""
	if DisplayServer.get_name() == "headless":
		hud.toast("Screenshot needs a window")
		ui_sound("ui_deny")   # lane prewarm
		return ""
	var tex := get_viewport().get_texture()
	var img: Image = tex.get_image() if tex != null else null
	if img == null or img.is_empty():
		hud.toast("Screenshot failed (no image)")
		ui_sound("ui_deny")   # lane prewarm
		return ""
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(screenshot_dir))
	var stamp := Time.get_datetime_string_from_system().replace(":", "-").replace("T", "_")
	var path := screenshot_dir + "colony_%s_%03d.png" % [stamp, Time.get_ticks_msec() % 1000]
	if img.save_png(path) != OK:
		hud.toast("Screenshot failed")
		return ""
	last_screenshot = path
	hud.toast("Screenshot saved: " + path.get_file())
	return path

# --- Worlds, saves --------------------------------------------------------------------

func quick_save() -> void:
	var err := SaveSystem.save_file(quick_path, uni, Settings.VERSION)
	hud.toast("Saved" if err == "" else "Save failed: " + err)

func quick_load() -> void:
	if net != null:
		hud.toast("Quick load is off in multiplayer")
		return
	load_game(quick_path)

## Load a save file into a fresh sim and switch to it. Returns false (and toasts) on failure.
func load_game(path: String) -> bool:
	var u = Universe.new()
	var err := SaveSystem.load_file(path, u)
	if err != "":
		hud.toast("Load failed: " + err)
		return false
	HostColony.jobs_after_load(u.home, prefs != null and prefs.jobs)   # lane v021-J2: the jobs setting on a disk load
	_attach(u)
	hud.toast("Loaded")
	return true

## New game: the difficulty goes in as a command at tick 0. citizens (lane cit-bal): 1 = self-running citizens,
## 0 = the old colony, -1 = whatever Sim.citizens_new_worlds says (tools and tests); the static is restored after.
## gen (BIO-GEN): the world gen, Sim.GEN_GAME (biome worlds) unless a tool asks for 1.
func start_new_game(seed: int, difficulty: int, citizens: int = -1, gen: int = Sim.GEN_GAME, jobs: int = -1) -> void:
	var s = new_sim(seed, difficulty, citizens, gen, jobs)
	_attach(s)
	hud_survival.show_help()
	hud.toast("Landed on seed %d (%s)" % [s.seed, Defs.DIFFICULTY_NAMES[difficulty]])

## A new game's sim (seed, difficulty; citizens 1 / 0 = on / off, -1 = Sim's default; gen = the world gen, by default
## Sim.GEN_GAME: every world the game creates is a biome world). Lane server-mode: shared with game/server_main.gd,
## which lands a world with no view.
## jobs (lane v021-J2): 1 / 0 = wage jobs on / off, -1 = HostColony.jobs_new_worlds (off: tools and tests).
static func new_sim(seed: int, difficulty: int, citizens: int = -1, gen: int = Sim.GEN_GAME, jobs: int = -1):
	var was: bool = Sim.citizens_new_worlds
	if citizens >= 0:
		Sim.citizens_new_worlds = citizens == 1
	var was_j: bool = HostColony.jobs_new_worlds
	if jobs >= 0:
		HostColony.jobs_new_worlds = jobs == 1
	var s = Sim.new()
	s.new_game(seed & 0x7fffffff, -1, -1, gen)
	Sim.citizens_new_worlds = was
	HostColony.jobs_new_worlds = was_j
	s.enqueue(Commands.set_difficulty(0, difficulty))
	return s

## Lane sandbox: a sandbox world's rules (+ the developed town) at creation, from its meta (else nothing). Lane
## server-mode: shared with game/server_main.gd.
static func land_sandbox(s, meta: Dictionary) -> void:
	if is_dev_city(meta):   # lane exchange-start: the dev-only Developed city (a survival world, not a sandbox)
		var c0 := Time.get_ticks_usec()
		var r: Dictionary = preload("res://sim/dev_city.gd").setup_new(s)
		print("Developed city created in %.1f ms (%d people, exchange open on econ day %d, %d kinds missed)" % [
			(Time.get_ticks_usec() - c0) / 1000.0, int(r.get("people", 0)), int(r.get("open_day", -1)),
			(r.get("missed", []) as Array).size()])
		return
	if String(meta.get("world_type", "")) != "sandbox":
		return
	var t0 := Time.get_ticks_usec()
	preload("res://sim/sandbox.gd").setup_new(s, String(meta.get("sandbox_start", "town")), bool(meta.get("instant_build", true)))
	print("Sandbox world created (%s) in %.1f ms" % [String(meta.get("sandbox_start", "town")), (Time.get_ticks_usec() - t0) / 1000.0])

## Lane exchange-start: a world created as the dev-only Developed city (sim/dev_city.gd; meta key dev_start "city").
static func is_dev_city(meta: Dictionary) -> bool:
	return String(meta.get("dev_start", "")) == "city" and String(meta.get("world_type", "survival")) != "sandbox"

## Lane exchange-start: the citizens setting a new world lands with (the Developed city is always a citizens world).
static func land_citizens(meta: Dictionary, pref_on: bool) -> int:
	return 1 if pref_on or is_dev_city(meta) else 0

## Create New World finished on the title: land, then save at once so the world can be played again.
func _on_new_world(id: String) -> void:
	var meta: Dictionary = world_store.world_meta(id)
	if meta.is_empty():
		hud.toast("World not found")
		return
	_stop_other_server(id)   # lane prewarm
	if is_dev_city(meta):   # lane exchange-start: building the city takes seconds, so a card says so first
		var card := _busy_card("Building the developed city...")
		await get_tree().process_frame
		await get_tree().process_frame
		_land_new_world(id)
		card.queue_free()
		if load_error != "":
			hud.toast(load_error)
		return
	_land_new_world(id)
	if load_error != "":
		hud.toast(load_error)
		return
	_open_landing_laws()

## Lane exchange-start: a plain full-screen card over everything while the game is busy for a few seconds.
func _busy_card(text: String) -> CanvasLayer:
	return load("res://game/lock_wait.gd").card(self, text)

## Lane server-mode step 0: land a world that has only its meta (Create New World, and + New world, whose
## Create writes no save) and save it at once: the one recipe for both. "" = landed and saved, else why not
## (nothing landed when the meta is gone). The Landing laws card is the single-player caller's (never in MP).
func _land_new_world(id: String) -> String:
	load_error = ""
	var meta: Dictionary = world_store.world_meta(id)
	if meta.is_empty():
		return "world not found"
	var held: Dictionary = WorldLock.take(world_store.world_dir(id), "game")   # lane save-safe: before anything is written
	if not held.is_empty():
		load_error = busy_line(held)
		return load_error
	# Lane cit-bal: new worlds land with self-running citizens unless the player turned them off (/citizens off).
	start_new_game(int(meta.get("seed", 0)), int(meta.get("difficulty", Defs.Difficulty.CHILL)), land_citizens(meta, prefs.citizens),
		Sim.GEN_GAME, 1 if prefs.jobs else 0)   # lane v021-J2: the jobs setting
	land_sandbox(sim, meta)   # lane sandbox: rules on (+ the developed town) at creation
	_enter_world(id, meta)
	return save_world()

## Lane landing-laws: a NEW citizens world (here only: never a load) opens the Landing laws card once. Not in a sandbox
## (a developed test town) nor a shared world (main cannot hold a lockstep world still). The controls card waits.
## Lane cit-crew2-land: the landing tick runs first (the clock's own first step: host_colony._land puts the party and
## the crate down), so the card is read over the landed camp, not an empty world. The card stamps its pick with the
## tick after it, so the pick is still an ordinary command, applied at the start of the next step.
func _open_landing_laws() -> void:
	if landing_laws == null or net != null or my_colony() == null or my_colony().cit == null or my_colony().sandbox:
		return
	var host = my_colony().cit_host
	if host != null and not host.landed and not sim.paused and not my_defeated():
		uni.step()
	if landing_laws.open():
		hud_survival.close_help()

## Play an existing world from the world list.
func play_world(id: String) -> bool:
	# Lane sm2-lock: never open a world another process has (a server, or another game): two writers of one save.
	# Lane save-safe: the lock is taken before anything there is read or repaired, so of two games only one does it.
	var dir: String = world_store.world_dir(id) if id != "" else ""
	var held: Dictionary = WorldLock.take(dir, "game")
	if not held.is_empty():
		load_error = busy_line(held)
		if title != null and title.visible and title.current_page() == "worlds" and title.has_method("world_busy"):
			title.world_busy(id, load_error, int(held.get("port", 0)) if String(held.get("kind", "")) == "server" else 0)
		else:
			hud.toast("Load failed: " + load_error)
		return false
	var undone: Dictionary = Backup.undo_restore(dir) if dir != "" else {"note": "", "error": ""}
	var u = Universe.new()
	var err: String = undone.error if undone.error != "" else world_store.load_sim(id, u)
	load_error = err
	if err != "":
		if id != _lock_id:
			WorldLock.release(dir, "game")
		hud.toast("Load failed: " + err)
		return false
	HostColony.jobs_after_load(u.home, prefs != null and prefs.jobs)   # lane v021-J2: the jobs setting on a disk load
	_stop_other_server(id)   # lane prewarm
	_attach(u)
	_enter_world(id, world_store.world_meta(id))
	var told: String = undone.note if undone.note != "" else String(world_store.undo_notes.get(id, ""))   # lane bid-order
	world_store.undo_notes.erase(id)
	var note: String = world_store.load_note if world_store.load_note != "" else told
	if note == "":
		hud.toast("Welcome back to " + planet_name)
	else:
		# An older save was loaded (or a newer one never landed): never silent, and held longer than a normal toast.
		hud.toast(note)
		if "_toast_until" in hud:
			hud._toast_until = Time.get_ticks_msec() + LOAD_NOTE_MS
		print("Project Colony: world '%s': %s" % [id, note])
	return true

func _enter_world(id: String, meta: Dictionary) -> void:
	world_id = id
	_lock_world(id)   # lane sm2-lock
	planet_name = WorldStore.shown_planet(meta.get("planet_name"), sim.seed)   # lane v021-names: meta wins, seed = fallback
	var h: String = String(meta.get("hand", "")) if meta.get("hand") is String else ""
	recent = recent_from_meta(meta, h)             # lane qol: the off-hand (old saves: the next recent / hotbar building)
	set_hand(h, false)                             # pre-menu-bar saves have no "hand": they load empty-handed
	hud_survival.set_planet(planet_name)
	_play_t = 0.0
	prewarm()   # lane prewarm

## Lane prewarm (the day-2 hitch): the first Build open and the first map open compiled their shaders on the
## player's first press (llvmpipe: ~1.2 s and ~0.65 s frames). game/prewarm.gd draws, under a still of the last
## frame, real Build mode (at the hero zoom, then at its enter zoom) and the map right after a world comes up (lane prewarm2),
## once per process, never on the headless display.
func prewarm() -> void:
	if not Prewarm.wanted() or not is_inside_tree():
		return
	var p = Prewarm.new(self)
	add_child(p)
	p.start()

## Save the running world into its folder (dev games: rotating autosaves in save_dir). "" = ok.
func save_world() -> String:
	if net != null and net.role == "client":
		return ""                              # lane lockstep: a guest never saves (the host owns the world)
	if world_id == "":
		return _dev_autosave()
	var meta: Dictionary = world_store.world_meta(world_id)
	meta["recent"] = recent.duplicate()
	meta["hand"] = build_kind
	if my_colony() != null and my_colony().sandbox:
		meta["world_type"] = "sandbox"          # lane sandbox: the world list tag follows /sandbox on|off
	else:
		meta.erase("world_type")
	meta.erase("hotbar")                       # pre-menu-bar keys (read once by recent_from_meta)
	meta.erase("slot")
	world_store.save_meta(meta)
	world_store.add_play_time(world_id, _play_t)
	_play_t = 0.0
	return world_store.save_sim(world_id, uni, Settings.VERSION)

## MP-VIEW: my pid for the attached sim: the session's (net.my_pid) when one is attached, else the --me=K debug flag,
## else 0; clamped to the sim's players so a bad flag (or a pid not in this world yet) never indexes past them.
func _pick_me() -> int:
	var k := 0
	var flag := false
	if net != null and int(net.my_pid) >= 0:
		Contract.bind_net(net)   # MP-UI hand-off 1: the UI's MY pid reads this same session (idempotent)
		k = Contract.me_pid()    # = net.my_pid (or a test's Contract.me_override): main.me and the UI agree
	elif me_flag != "":
		k = me_flag.to_int()
		flag = true
	if sim == null:
		return 0
	k = clampi(k, 0, sim.players.size() - 1)
	if flag:
		Contract.me_override = k   # lead 12-09: --me=K (debug flag only) -> the HUD's Contract.me() is the viewed player too
	return k

## MP-VIEW: hand `me` to every node under main that declares it (`var me := 0`), and to main's own helper objects that
## live outside the tree (RefCounted views held in a main variable). Runs at every attach and whenever `me` changes;
## never per frame (it walks the tree).
func _push_me() -> void:
	for n in find_children("*", "", true, false):
		if n != net and "me" in n:
			n.me = me
	for prop in get_property_list():
		if (int(prop.usage) & PROPERTY_USAGE_SCRIPT_VARIABLE) == 0 or String(prop.name) == "net":
			continue
		var o: Variant = get(prop.name)
		if typeof(o) == TYPE_OBJECT and is_instance_valid(o) and not (o is Node) and "me" in o:
			o.me = me

## MP-VIEW: the view's reads of MY things. me == 0 reads the compat fields exactly as before (one player: unchanged).
## SPACE: null while I have no colony in the world I see.
func my_colony():
	return sim.colony if me == 0 else MeView.colony(sim, me)

## My building `id` in the world I see, null = none (or no colony of mine here).
func my_building(id: int):
	var c = my_colony()
	return c.building(id) if c != null else null

## MP-VIEW: frozen / game over is MY player's `defeated` (sim.game_over is the acting player's = player 0's).
func my_defeated() -> bool:
	if sim == null:
		return false
	return sim.game_over if me == 0 else bool(MeView.player(sim, me).defeated)

## v030-clicks 12: my colony is lost in a single-player world (a hosted one goes on: his people land again, also when he
## is the only one in it, sim._lost_pass). Only then do the autosave, the save on closing
## the window and Save & Quit skip: a lost world never overwrites the last good save, but a lost HOST must keep saving
## the world his friends still play in (nobody else can: a guest never saves it).
func lost_alone() -> bool:
	return my_defeated() and not sim.mp_world()

func my_hero_tile() -> Vector2i:
	return sim.hero_tile() if me == 0 else sim.hero_tile_for(me)

func my_hero_step(t: Vector2i, dig: bool = false) -> String:
	return sim.hero_step(t, dig) if me == 0 else sim.hero_step_for(t, me, dig)

func my_placement_error(kind: String, x: int, y: int, lv := -1) -> String:
	var wet: String = MeView.swim_why(sim, me)          # small-9: the sim refuses this before it looks at the ground
	if wet != "":
		return wet
	return sim.placement_error(kind, x, y, lv) if me == 0 else sim.placement_error_for(kind, x, y, me, lv)

## first-hour job 6: "too far from the colony" (sim words, others compare them) as the whole rule and the way home.
## Every other refusal is passed on with `pre` before it.
static func land_rule() -> String:
	return "You can build within %d tiles of your own landing place." % Defs.COLONY_RADIUS

func refusal_words(err: String, pre := "") -> String:
	if err == MeView.E_SWIM:
		return err                       # a whole sentence: not about this spot
	if err != Outposts.E_TOO_FAR or my_colony() == null:
		return pre + err
	var home: Vector2i = my_colony().home
	var h := my_hero_tile()
	var d := Defs.tile_dist(h, home)
	if d <= Defs.COLONY_RADIUS:
		return land_rule()               # the hero is at home, only the spot is too far out
	return "%s Home is %d tiles to the %s." % [land_rule(), d, RaidWords.way([home.x, home.y], [h.x, h.y])]

## v0.2.4 wire: the footprint of the building in hand (its level's lot: 3x3 from L2).
func hand_size() -> Vector2i:
	if build_lv >= 0:
		return Levels.size(build_kind, build_lv)
	return Defs.bdef(build_kind).size

## mp (lane lockstep): a multiplayer world: never touch the sim's state here (every machine must keep the same).
## keep (MP-VIEW): a re-attach after a join (the session's attached(s, false)): every machine re-loaded the same world
## at the same turn, so the camera (unwrapped x, laps, floating origin), the map, build mode, the open screens, the Esc
## menu, held keys and the selection all stay; only the views that hold the old Sim object are re-pointed.
## SPACE: w = the game's Universe, or a lone Sim. The view opens on home; with keep it stays on the planet it showed.
func _attach(w, mp := false, keep := false) -> void:
	_att_steps.clear()   # v021-drop (diagnostics)
	_att_us = Time.get_ticks_usec()
	var seen: int = space_ui.view.body() if keep and uni != null and sim != null and space_ui != null else 0   # SPACE: the planet I looked at
	uni = Universe.around(w)
	keep = keep and uni.bodies.has(seen)   # (that planet is gone: start over at home)
	var s = uni.bodies.get(seen, uni.home) if seen > 0 else uni.home
	sim = s
	var k := _pick_me()   # MP-VIEW: before the view resets, so the camera lands on MY hero
	if k != me:
		me = k            # (the setter pushes it)
	else:
		_push_me()
	_att_mark("me")
	if sleep != null and not keep:
		sleep.wake_up("")               # lane qol: a load / new game never starts asleep
	if not mp:
		uni.paused = false          # a loaded world always starts running (older saves stored the Esc menu's pause)
	clock.sim = uni
	clock.reset()
	trade_screen.sim = s   # lane trade
	_army_ui_attach(s, keep)   # army-ui
	_att_mark("clock+army")
	chunks.setup(sim.world, keep)
	_att_mark("chunks.setup")
	if keep:
		_repoint_view()
		map_view.reset(s, true)
		_att_mark("map")
		_setup_minimap()
		_att_mark("minimap")
		if cit_ui != null: cit_ui.sync()
		_att_mark("cit_ui")
		return
	if space_ui != null:
		space_ui.reset()
	_fresh_view(s)
	if mp and s.players.size() > 1:   # (a host who opens his world alone: no friend waits, no cover)
		chunks.cover_landing()   # lane join-hitch: a friend who joins again sees no bare ground
	# A save keeps the intents that were held when it was written (move, attack, gather): drop every
	# held input and stop them at the loaded tick, or the hero walks and swings on with no key down.
	if not mp:
		var stop: Dictionary = Commands.move(s.tick, 0, 0)
		stop["gait"] = "walk"
		s.enqueue(stop)
		s.enqueue(Commands.attack(s.tick, false, 0))
		s.enqueue(Commands.gather(s.tick, -1, 0))
	_menu_paused = false
	_close_screens()
	title.visible = false
	hud.close_menu()
	playing = true
	_autosave_t = 0.0
	_show_now()

## Every view starts over on Sim `s`: nothing picked, held, placed or drawn stays from the world shown before.
func _fresh_view(s) -> void:
	_pend.clear()
	_reset_view()
	end_build()
	deselect()
	close_map()
	map_view.reset(s)
	_setup_minimap()
	_held.clear()
	_w_down = false
	_sprint_latched = false
	_sent_gather = -1
	_sent_attack = [false, 0]
	_attack_click_id = 0
	_release_hands()

func _close_screens() -> void:
	if landing_laws != null:
		landing_laws.dismiss()   # lane landing-laws: another world under the card: hide it, send nothing
	for scr in [console, inventory, storage_screen, overview, tech_screen, econ_screen, trade_screen] + ([civ_desk] if civ_desk != null else []):   # lane econui, lane trade, civs-c2
		if scr.is_open():
			scr.close()

## SPACE: windows that hold on to the planet they were opened on: a harbour's lines and board, a waypoint's or a ship's
## name, a letter being written. (A re-attach is the same planet: _repoint_view gives them the new one, and they stay.)
func _close_old_ground() -> void:
	for w in [hud_colony.ports_row.lines_win, hud_colony.ports_row.board_win, wp_dialog]:
		if w != null:
			w.close()
	if letters_ui != null:
		letters_ui.write_dialog.cancel()

func _show_now() -> void:
	if cit_ui != null: cit_ui.sync()   # lane cit-ui
	# v021-fixup: fill the top bar on the first frame in the world (view only): the 4 Hz HUD timer and the ticker's
	# poll otherwise left the resource row blank for up to ~0.75 s after a multiplayer join.
	_hud_timer = 0.0
	hud_colony.poll_now()

## SPACE: my hero is not on the planet I look at (game/planet_view.gd): the camera is my own eye.
func hero_away() -> bool:
	return space_ui != null and space_ui.view.afar

## The same, asked by something only the hero can do: true = he is not here, and I was told where he is.
func hero_far() -> bool:
	if not hero_away():
		return false
	hud.toast(space_ui.view.hero_line())
	ui_sound("ui_deny")
	return true

## Where the camera belongs, in sub units: my hero, or my own eye while he is not here.
func _eye_x() -> int:
	return space_ui.view.sub_x() if hero_away() else MeView.hero_x(sim, me)

func _eye_y() -> int:
	return space_ui.view.sub_y() if hero_away() else MeView.hero_y(sim, me)

## SPACE: every view shows planet `id` from now on. The game itself (clock, pause, saves, session) goes on as it was.
func show_body(id: int) -> void:
	var s = uni.bodies.get(id)
	if s == null or s == sim:
		return
	var from: int = space_ui.view.body()
	if uni.where(me) == from:   # my hero stays behind: he stops, or he walks and swings on with no key down
		if _sent_move != Vector2i.ZERO:
			var stop: Dictionary = Commands.move(sim.tick, 0, 0)
			stop["gait"] = "walk"
			_enq(stop)
		if _sent_attack[0]:
			_enq(Commands.attack(sim.tick, false, 0))
		if _sent_gather >= 0:
			_enq(Commands.gather(sim.tick, -1, 0))
	_att_steps.clear()           # where a turn to another planet spends its time (tools/qa prints it)
	_att_us = Time.get_ticks_usec()
	_close_screens()
	_close_old_ground()
	space_ui.close()
	menus.close_all()
	_att_mark("close")
	sim = s
	trade_screen.sim = s
	_army_ui_attach(s, false)
	_att_mark("army")
	chunks.clear()               # the old planet's squares go first: nothing of them is dressed for the new one
	chunks.setup(s.world)
	chunks.at_once()
	_att_mark("chunks")
	space_ui.view.turned(from, id)
	hud_survival.set_planet(planet_name if id == uni.HOME else uni.body_name(id))   # the name over the day, top left
	_fresh_view(s)
	_att_mark("fresh")
	_show_now()
	_att_mark("hud")

## v021-drop (diagnostics): _net_attached logs where a slow (>= 200 ms) re-attach spent its time (MP log lines only).
var _att_steps: Array[String] = []
var _att_us := 0

func _att_mark(step: String) -> void:
	var now := Time.get_ticks_usec()
	_att_steps.append("%s %d" % [step, (now - _att_us) / 1000])
	_att_us = now

## MP-VIEW: _attach(keep): drop what was drawn from the old Sim object (it is rebuilt from the re-loaded one next frame;
## the ground stays up and is made again a few chunks per frame: chunk_renderer.setup)
## but keep the camera: the unwrapped x, laps and the floating origin carry on (the re-loaded hero stands where it was).
func _repoint_view() -> void:
	colony_view.reset()
	_att_mark("colony_view")
	civ_layer.reset()
	if border_layer != null:
		border_layer.reset()   # v0.2.3 outposts
	wp_dialog.sim = sim        # join-6: windows that keep the Sim they were opened with (their commands went to the old one)
	if letters_ui != null:
		letters_ui.write_dialog.sim = sim
	for w in [hud_colony.ports_row.lines_win, hud_colony.ports_row.board_win]:
		if w != null:
			w.sim = sim
	caravan_layer.reset()
	army_view.reset()   # lane army-view
	courier_layer.reset()   # lane letters
	_att_mark("layers")
	if selected_id != 0:
		if my_building(selected_id) != null:
			select_building(selected_id)        # (the building panel re-reads the re-loaded sim)
		else:
			deselect()

func load_latest() -> void:
	if world_id != "" and world_store.has_save(world_id):
		if play_world(world_id):
			return
	elif world_id == "":
		var newest := ""
		var best := -1
		for p in [quick_path, _auto_path(0), _auto_path(1), _auto_path(2)]:
			if FileAccess.file_exists(p) and FileAccess.get_modified_time(p) > best:
				best = FileAccess.get_modified_time(p)
				newest = p
		if newest != "" and load_game(newest):
			return
	quit_to_title()

func quit_to_title() -> void:
	if _menu_paused:
		uni.paused = false          # the Esc menu's pause is not game state: never save it (QA-2: worlds loaded frozen)
	if playing and not lost_alone():
		_autosave_t = 0.0
		var err := save_world()
		if err != "" and Time.get_ticks_msec() - _quit_fail_ms > QUIT_RETRY_MS:
			# Save & Quit never leaves on a failed save without saying so (the title would hide the toast): stay in
			# the world, say why; a second Save & Quit soon after leaves without saving.
			_quit_fail_ms = Time.get_ticks_msec()
			close_menu()
			hud.toast("Save failed (%s): still playing. Save & Quit again to leave WITHOUT saving." % err)
			if "_toast_until" in hud:
				hud._toast_until = Time.get_ticks_msec() + LOAD_NOTE_MS
			print("Project Colony: Save & Quit could not save world '%s': %s" % [world_id, err])
			return
		if not _is_guest():                # MP-VIEW: a guest saves nothing (save_world returns ""): never "Autosaved"
			hud.toast("Autosaved" if err == "" else "Left without saving: " + err)
	_net_close()
	playing = false
	_unlock_world()   # lane sm2-lock
	close_map()
	end_build()
	deselect()
	hud.close_menu()
	_menu_paused = false
	for scr in [console, inventory, storage_screen, overview, tech_screen, econ_screen, trade_screen] + ([civ_desk] if civ_desk != null else []):   # lane econui, lane trade, civs-c2
		if scr.is_open():
			scr.close()
	space_ui.reset()
	_army_ui_attach(null, false)   # army-ui: back at the title: no squads, no tool, no screen
	chunks.far_close()
	title.open()

func _auto_path(i: int) -> String:
	return save_dir + "auto_%d.json" % i

func autosave() -> void:
	_autosave_t = 0.0
	var err := save_world()
	if _is_guest():
		return                         # MP-VIEW: a guest never saves (the host owns the world): no "Autosaved"
	hud.toast("Autosaved" if err == "" else "Autosave failed: " + err)

## MP-VIEW: every command the view makes. --me=K with no session (a local --mp-players world): my PLAYER commands carry
## by = K so they act on MY colony, as a session stamps them (WORLD ones carry none: the sim drops a player's WORLD
## command). me == 0 or any session: exactly Sim.enqueue.
func _enq(cmd: Dictionary) -> void:
	if me != 0 and sim.net_out == null and Commands.scope_of(String(cmd.get("type", ""))) == Commands.PLAYER:
		cmd["by"] = me
	if uni.has_space() or String(cmd.get("type", "")) in uni.SHIP_ORDERS:   # SPACE: ship orders and away worlds go through the Universe
		uni.send(space_ui.view.body(), cmd)
		return
	sim.enqueue(cmd)

## lane news-said: a war card's Show button: the map with this tile in the middle.
func show_on_map(tx: float, ty: float) -> void:
	if sim == null or not playing:
		return
	if not map_view.visible:
		press_menu(menus.slot_of("map"))
	_army_ui_look(tx, ty)

## small-9: the alarm card's Show button, also on an open page or window: those shut, so he sees the place.
func show_army(tx: float, ty: float) -> void:
	if landing_laws == null or not landing_laws.is_open():     # shut, that one would choose for him
		hud.shut_windows()
	_army_ui_look(tx, ty)

## civs-c2: the Diplomacy desk at civilization `cid` (-1 = whoever needs me most). Multiplayer: the letters' own desk.
func open_diplomacy(cid := -1, pid := -1) -> void:
	if sim == null or not playing:
		return
	if trade_screen.is_open():
		trade_screen.close()
	if net != null:
		if letters_ui != null and letters_ui.is_on():
			letters_ui.open_deals(pid)
			if pid < 0:
				letters_ui.desk.show_civ(cid)
		return
	if civ_desk == null:
		civ_desk = DiploScreen.new()
		civ_desk.solo = true
		add_child(civ_desk)
		civ_desk.sim_fn = func(): return sim
		civ_desk.infos_fn = func(): return []
		civ_desk.roster_fn = func(): return {}
		civ_desk.enq = _enq
		hud.add_window(civ_desk.panel)
	civ_desk.open(me)
	civ_desk.show_civ(cid)

func _is_guest() -> bool:
	return net != null and net.role == "client"

func _dev_autosave() -> String:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(save_dir))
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
	return SaveSystem.save_file(path, uni, Settings.VERSION)

# --- Map view ----------------------------------------------------------------------------

func toggle_map() -> void:
	if map_view.visible:
		close_map()
	else:
		open_map()

## The map's centre when it opens (tiles): the camera's x, the hero's row. Lane prewarm uses it too.
func map_centre() -> Vector2:
	return Vector2(_ux / float(Defs.SUB), _eye_y() / float(Defs.SUB))

func open_map() -> void:
	_end_map_slide()   # lane qol: a plain open (M / 3) is never half faded
	var c := map_centre()
	map_view.open(sim, c.x, c.y)
	world_root.visible = false
	_release_hands()

func close_map() -> void:
	if map_view == null:
		return
	map_view.visible = false
	map_view.ghost = []
	_world_under_map = false   # lane qol
	map_view.modulate.a = 1.0
	world_root.visible = true
	_map_pressing = false
	_map_dragging = false

## Map mode mouse: wheel zooms, left/middle drag pans, a left click (no drag) places the building in hand anywhere
## in the build zone, or (empty hand) opens a building. Right click drops the building in hand; with an empty hand
## it edits the waypoint under the cursor or pins a new one (simp-a: one place rule, left places, right cancels).
func _map_input(e: InputEvent) -> void:
	if army_overlay != null and army_overlay.map_input(e):   # army-ui
		return
	if e is InputEventMouseButton:
		if e.pressed and e.button_index == MOUSE_BUTTON_WHEEL_UP:
			if map_view.at_closest_zoom():         # lane qol: one more step in = back to the world
				zoom_in_from_map()
			else:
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
					if build_kind != "":
						_update_ghost_at(e.position)
						try_place()
					else:
						_map_click(e.position)
				_map_pressing = false
				_map_dragging = false
		elif e.pressed and e.button_index == MOUSE_BUTTON_RIGHT:
			if build_kind != "":
				stow_hand()               # simp-a: right drops the building in hand (F / the wheel brings it back)
			elif _wp_edit_at(e.position):   # mapfog: a waypoint under the cursor = edit it
				pass
			else:
				deselect()
				_wp_map_new(e.position)   # mapfog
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
	var id: int = map_view.pick_building(sp)
	if id != 0:
		select_building(id)
	else:
		deselect()

## nits-3: "While you were away" reaches the badge's corner in a narrow window, and the badge (layer 10) printed over it:
## it hides while they meet, as it does over the full screens.
func away_over_badge() -> bool:
	var card: Control = hud_survival.away_card
	return card.is_visible_in_tree() and card.get_global_rect().intersects(hud.status_label.get_global_rect())

## Top-right badge: game speed and the camera zoom preset, e.g. "Speed 1x   Zoom 0.5x" (or "PAUSED").
static func status_text(paused: bool, speed: int, z: float) -> String:
	var zs := ("%d" % int(z)) if is_equal_approx(z, roundf(z)) else String.num(z, 2)
	return "%s   Zoom %sx" % ["PAUSED" if paused else "Speed %dx" % speed, zs]

## Lane prewarm: the badge's zoom: the map's own zoom (px per tile) while the map is up, else the world camera's.
## (It always passed the world zoom, so over the map it said e.g. "Zoom 2x" while the map drew 3 px per tile.)
## A map drawn at the prewarm's 1% is not "up".
func badge_zoom() -> float:
	if map_view != null and map_view.visible and map_view.modulate.a > Prewarm.ALPHA * 2.0:
		return map_view.zoom_readout()
	return zoom

## How the sim's answers to my own order begin (a refusal): said at once, in front of waiting news. Those of the space
## part are in sim.answers, however they begin.
const ANSWERS := ["Can't ", "You can't ", "No free job at", "No free ground", "No way out", "No charter: "]
var _said_world := 0             # the universe whose news the HUD is telling (instance id)

## lane news-said: every message of this batch that is mine (to me, or to everyone), in order: the HUD shows them one
## after the other. It used to show the newest only, so "declared war on you" was lost behind "the offer ran out".
func _say_events() -> void:
	var mp := MeView.is_mp(sim)
	var answered := false
	for i in sim.events.size():
		if mp and not MeView.event_is_mine(sim, i, me):
			continue
		var raw := String(sim.events[i])
		var text: String = Contract.hide_unmet(sim, raw)     # ui-left: never a civ I have not met
		if not answered and (raw in sim.answers or ANSWERS.any(func(a): return raw.begins_with(a))):
			answered = true
			hud.toast(text)
		else:
			hud.news(text, [], 2500, _civ_said(raw))

## Did a civ say it to me (its words are in my trade news too)? Those are not dropped when many messages wait.
func _civ_said(text: String) -> bool:
	var tr = MeView.trade(sim, me)
	if tr == null:
		return false
	for i in range(tr.news.size() - 1, maxi(-1, tr.news.size() - 13), -1):
		if String(tr.news[i].text) == text:
			return true
	return false

func _update_hud() -> void:
	if _said_world != uni.get_instance_id():    # another world, not a look at another planet: that one's news goes on
		_said_world = uni.get_instance_id()
		hud.clear_news()
	if space_ui != null and (uni.has_away() or space_ui.view.has_late()):
		space_ui.view.other_news()
	if not sim.events.is_empty():
		if helper != null:
			helper.events.feed(sim, me)   # the "?" helper's history of my messages (client-side, never saved)
		_say_events()
		sim.events.clear()
		sim.event_to.clear()   # (Sim.event: the parallel recipient list)
		sim.answers.clear()
	hud.set_status(status_text(sim.paused, sim.speed, badge_zoom()))
	hud_colony.refresh(sim, selected_id)
	hud_survival.refresh(sim)
	hud.notice_off_banner()
	if build_mode != null and (build_mode.is_active() or hero_away()):
		build_mode.sync_hero_bars()   # lane buildmode: the hero's Health / Pack bars stay hidden in Build mode
	if storage_screen.is_open():
		var sb = my_building(storage_screen.storage_id)
		if storage_far(sb):
			storage_screen.close()          # knocked out, teleported or the building is gone
		else:
			storage_screen.refresh(sim)
	if inventory.is_open():
		inventory.refresh(sim)
	if overview.is_open():
		overview.refresh(sim)
	if trade_screen.is_open():   # lane trade
		trade_screen.refresh(sim)
	space_ui.refresh()
	if not hud.debug_label.visible:
		_worst_frame_ms = 0.0
		return
	var t: Vector2i = my_hero_tile()
	hud.debug_label.text = "\n".join([
		"FPS %d   frame %.2f ms (worst %.1f)" % [Engine.get_frames_per_second(), _frame_ms, _worst_frame_ms],
		"Sim %d ticks/s (target %d at %dx)%s   tick %d" % [clock.ticks_last_second, Defs.TICK_RATE * sim.speed, sim.speed, "  PAUSED" if sim.paused else "", sim.tick],
		"Hero tile %d, %d   lap %d   %s   %s" % [t.x, t.y, laps, Defs.TERRAIN_NAMES[sim.world.tile(t.x, t.y)], gait],
		"Chunks %d drawn, %d cached   worst build %.2f ms" % [chunks.loaded_count(), sim.world.cached_count(), chunks.worst_build_ms],
		"Seed %d   zoom %sx   %s" % [sim.seed, str(zoom), renderer_name()],
		"Creatures %d   lights %d (%s)   map chunks %d   day_time %d" % [sim.creatures.list.size(), night.light_count, night.mode, map_view.chunks_built, sim.day_time],
		"World %s   planet %s   hand %s   left %s" % [world_id if world_id != "" else "(dev)", planet_name, build_kind if build_kind != "" else "empty", _left_mode],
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

## Lane world-fog: true when the fog hides tile t / the tile under screen point sp (unexplored, MP: by me).
## Hover and pick ignore what stands there (cursor coordinates still show).
func fog_hides_tile(t: Vector2i) -> bool:
	return world_fog != null and world_fog.hides_tile(t)

func fog_hides_at(sp: Vector2) -> bool:
	return world_fog != null and world_fog.hides_tile(screen_to_tile(sp))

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

func _mouse_pos() -> Vector2:
	return mouse_override if mouse_override != null else get_viewport().get_mouse_position()

# --- Hands: break / attack / deconstruct (left), place / use (right) ---------------------

## Break reach actually honoured by the sim (Defs.HERO_REACH caps it until stage 2 raises it).
static func break_reach() -> int:
	return mini(BREAK_REACH, Defs.HERO_REACH)

func _dist(t: Vector2i) -> int:
	if hero_away():
		return 0   # SPACE: a town without its hero is run from afar: only hero work needs him (hero_far)
	return Defs.tile_dist(my_hero_tile(), t)

## The finished-or-site building under a tile, or 0.
func building_at(t: Vector2i) -> int:
	var bid = sim.world.blocked.get(Defs.tkey(t.x, t.y))
	if bid == null and sim.world.decks.has(Defs.tkey(t.x, t.y)):   # v0.2.2: a finished deck is open ground, not blocked
		return Bridges.at(my_colony(), t.x, t.y) if my_colony() != null else 0
	return int(bid) if bid != null else 0

## v0.2.4 wire: the building under screen point sp and the tile to measure reach from, [id, tile]. The ground
## tile's building first; when it has none, a tall level sprite drawn over that point (game/levels_view.gd pick:
## a tower's upper body stands over tiles behind its lot), measured from the tower's own lot. Only my buildings.
func building_under(sp: Vector2) -> Array:
	var t := screen_to_tile(sp)
	var bid := building_at(t)
	if bid != 0 or colony_view == null or colony_view.levels_view == null:
		return [bid, t]
	var id: int = colony_view.levels_view.pick(camera.position + (sp - screen_center()) / float(zoom))
	var b = my_building(id) if id != 0 else null
	if b == null:
		return [0, t]
	return [id, Vector2i(b.x, b.y)]

## v0.2.4 wire: a building's lot now (a leveled building's grows to 3x3 from L2).
func _lot_of(b) -> Vector2i:
	if Defs.is_bridge(String(b.kind)):   # v030-clicks 2: its whole span (the row's own size is one tile)
		return Vector2i(int(b.w), int(b.h))
	return Levels.size(b.kind, Levels.lv(b)) if Levels.has_levels(b.kind) else Defs.bdef(b.kind).size

## v0.2.4 wire: the selected colonists are fade points too (doc 6), so a tall building never hides the people
## being ordered: one point each up to SEL_FADE, beyond that one oval round the group (canvas px Vector4).
const SEL_FADE := 8
func _fade_selection() -> void:
	var lv = colony_view.levels_view if colony_view != null else null
	if lv == null or lv.fade == null:
		return
	var out: Array = []
	var ids: Dictionary = selection.selected if selection != null else {}
	if not ids.is_empty() and my_colony() != null:
		var pts: Array = []
		for a in my_colony().agents:
			if ids.has(a.id) and not a.inside:
				pts.append(colony_view.to_global(colony_view._lerp_pos(a)))
		if pts.size() <= SEL_FADE:
			for p in pts:
				out.append(Vector4(p.x, p.y, 10.0, 13.0))
		else:
			var c := Vector2.ZERO
			for p in pts:
				c += p
			c /= float(pts.size())
			var rx := 10.0
			var ry := 13.0
			for p in pts:
				rx = maxf(rx, absf(p.x - c.x) + 10.0)
				ry = maxf(ry, absf(p.y - c.y) + 13.0)
			out.append(Vector4(c.x, c.y + ry - 13.0, minf(rx, 160.0), minf(ry, 120.0)))
	if out != lv.fade.extra:
		lv.fade.extra = out

func _left_press(sp: Vector2) -> void:
	_left_held = true
	_left_mode = "swing"
	decon_t = 0.0
	_decon_id = 0
	if build_kind != "":
		_update_ghost_at(sp)
	# click-1222: a building in hand over good ground places it even with an animal at the pointer (the press used to
	# become a silent attack while the ghost was green). On a red ghost the press still attacks.
	var places: bool = build_kind != "" and ghost_ok and _dist(screen_to_tile(sp)) <= PLACE_REACH
	var cid := 0 if places else creature_at(sp)
	if cid != 0 and hero_far():
		_left_mode = ""
		return
	if cid != 0:
		_left_mode = "attack"
		_attack_click_id = cid          # hold to keep swinging at it (in reach)
		var c = sim.creatures.by_id(cid)
		if c != null:
			colony_view.hero_face = Vector2(Defs.wrap_delta_sub(c.x, MeView.hero_x(sim, me)), c.y - MeView.hero_y(sim, me)).normalized()
		return
	if build_kind != "":   # simp-a: one place rule. A building in hand: left places it (hold = keep placing), never gathers
		_left_mode = ""
		_place_press(sp)
		return
	var under := building_under(sp)              # v0.2.4 wire: a tower drawn over this point counts
	var t: Vector2i = under[1]
	var bid: int = under[0]
	if bid != 0:
		var b = my_building(bid)
		if b != null and can_take_down(b) and _dist(t) <= BREAK_REACH:
			var keeps := ColonyHud.keeps_toast(sim, b)   # lane v021-uipolish: a family's own building (jobs on) stays, a company's too
			if keeps != "":
				hud.toast(keeps)
				return
			if bridge_busy(b):
				hud.toast(BRIDGE_BUSY)
				return
			_left_mode = "decon"
			_decon_id = bid
		return
	if my_hero_step(t, true) != "" and _dist(t) <= break_reach():   # lane hauling: trunks and piles too
		if hero_far():
			_left_mode = ""
			return
		_left_mode = "gather"
		# lane v021-qol2: only a press on a bare stump (nothing else to do there) digs stumps for this hold
		_left_dig = Defs.DIG.has(sim.world.tile(t.x, t.y)) and my_hero_step(t) == ""

func _left_released() -> void:
	_left_held = false
	_place_held = false
	_left_mode = ""
	_decon_id = 0
	decon_t = 0.0

## v030-clicks 7: Build mode and command mode start the hero's own hold on building `id` (no hero there, so no reach):
## the same ring, the same 1.6 s, the same command. False = it is not mine to take down; its panel says why.
func hold_to_remove(id: int) -> bool:
	var b = my_building(id)
	if b == null or not can_take_down(b) or ColonyHud.keeps_toast(sim, b) != "":
		return false
	if bridge_busy(b):
		hud.toast(BRIDGE_BUSY)
		return false
	_left_held = true
	_left_mode = "decon"
	_decon_id = id
	decon_t = 0.0
	return true

## v030-clicks 2: what a hold may take down, for all three ways (hero, Build mode, Command mode): every kind the player
## builds. Bridges too: their rows say buildable false only because they are dragged from bank to bank.
static func can_take_down(b) -> bool:
	return bool(Defs.bdef(b.kind).get("buildable", true)) or Defs.is_bridge(String(b.kind))

## v030-clicks 2: true while my hero or a soldier of mine (a downed one too) stands on finished bridge b: its deck turns
## to water at once and they would fall in. A site has no deck, and cancelling an upgrade keeps the old one: never busy.
## Asked when a hold starts and just before its command goes out, never per frame.
func bridge_busy(b) -> bool:
	if not b.done or not Defs.is_bridge(String(b.kind)):
		return false
	if on_deck(b, my_hero_tile()):
		return true
	var army = sim.army
	if army == null:
		return false
	var fac: int = AD.player_faction(me)
	for u in army.n:
		if army.faction[u] != fac or army.state[u] == AD.St.FREE or army.state[u] == AD.St.GARRISON or army._aloft(u):
			continue
		if on_deck(b, Vector2i(army.x[u] / Defs.SUB, army.y[u] / Defs.SUB)):
			return true
	return false

## Is tile t one of bridge b's deck tiles? Every tile of the span, across the world seam too.
static func on_deck(b, t: Vector2i) -> bool:
	return t.y >= int(b.y) and t.y < int(b.y) + int(b.h) and posmod(t.x - int(b.x), Defs.WORLD_W) < int(b.w)

## Hold-to-deconstruct timing (and its end). Runs every frame; real seconds, stops while paused.
func _update_left(delta: float) -> void:
	if _left_mode != "decon" or not _left_held:
		return
	var b = my_building(_decon_id)
	# v030-clicks 7: building_under, the press's own rule: a hold on a tall tower's upper body counts too.
	if b == null or _modal() or map_view.visible or int(building_under(_mouse_pos())[0]) != _decon_id:
		decon_t = 0.0
		if b == null:
			_left_mode = ""
		return
	if sim.paused:
		return
	decon_t += delta
	if decon_t >= DECON_HOLD_S:
		if bridge_busy(b):   # v030-clicks 2: they walked on during the hold: nothing is sent
			hud.toast(BRIDGE_BUSY)
			_left_mode = ""
			decon_t = 0.0
			_decon_id = 0
			return
		if b.done:
			_enq(Contract.deconstruct(sim.tick, _decon_id))
		else:
			_enq(Commands.cancel(sim.tick, _decon_id))   # a site: cancel = full refund
		ui_sound("ui_cancel")
		if selected_id == _decon_id:
			deselect()
		_left_mode = ""
		decon_t = 0.0
		_decon_id = 0

## simp-a: one place rule. Right with a building in hand drops it (to the off-hand: F / the wheel brings it back);
## the road tool on a road takes that road up instead (refund). Empty hand: right opens a building, else deselects.
func _right_press(sp: Vector2) -> void:
	var t := screen_to_tile(sp)
	if build_kind != "":
		if _dist(t) > PLACE_REACH or not take_up_road(t):
			stow_hand()
		return
	if space_ui.press_ship(sp):                  # SPACE: a ship of mine that stands in the open
		return
	var under := building_under(sp)              # v0.2.4 wire: right click on a tower's body opens it
	var bid: int = under[0]
	if bid != 0:
		t = under[1]
	# v030-clicks 8: my own building opens from any distance (its panel only reads and orders; goods need the hero near)
	if bid != 0 and (_dist(t) <= PLACE_REACH or my_building(bid) != null):
		use_building(bid)
		return
	deselect()

## Right click with the road tool on my road at `t` takes it up (refund). False = no road tool or no road there. The
## hero's click checks his reach first; Build mode has none.
func take_up_road(t: Vector2i) -> bool:
	if build_kind != Contract.ROAD or my_colony() == null or not my_colony().is_road(t.x, t.y):
		return false
	_enq(Commands.road_remove(sim.tick, t.x, t.y))
	ui_sound("ui_cancel")
	return true

## Left press with a building in hand: place it here (in reach); holding keeps placing (_hold_place).
func _place_press(sp: Vector2) -> void:
	_place_held = true
	var t := screen_to_tile(sp)
	_update_ghost_at(sp)
	if _dist(t) <= PLACE_REACH:
		try_place()
	elif build_kind == Contract.ROAD:
		_last_place = t                 # nothing laid out of reach; a drag paves from here

## The storage screen can't stay open on `b`: it is gone, my hero is too far from it, or he is knocked out.
func storage_far(b) -> bool:
	return b == null or _dist(Vector2i(b.x, b.y)) > Defs.HERO_USE_REACH + 2 or MeView.hero_down(sim, me) > 0

## Right click on a building: storage/crate opens the storage screen (in reach), anything else its panel.
func use_building(id: int) -> void:
	if Contract.is_storage(sim, id) and not hero_away():   # (the chest window is the hero's own hands)
		if storage_far(my_building(id)):
			hud.toast("Walk closer to open it")
		else:
			open_storage(id)
	else:
		select_building(id)

## Holding left (building in hand) keeps placing as the cursor moves to fresh, valid ground.
func _hold_place() -> void:
	if not _place_held or build_kind == "" or map_view.visible or _modal():
		return
	if build_kind == Contract.ROAD:
		_hold_road()
		return
	if not ghost_ok:
		return
	var s: Vector2i = hand_size()
	if absi(Defs.wrap_dx(ghost_tile.x, _last_place.x)) < s.x and absi(ghost_tile.y - _last_place.y) < s.y:
		return
	try_place()

# --- Build placement, selection, gathering ----------------------------------------------

## Hold a building to place (as a pick). Kept for scripts and tests.
func begin_build(kind: String) -> void:
	set_hand(kind)

## Clears the placement ghost and tip (the recent strip keeps the building).
func end_build() -> void:
	ghost_ok = false
	if colony_view != null:
		colony_view.ghost_kind = ""
	if map_view != null:
		map_view.ghost = []
	if hud_colony != null and hud_colony.tip != null:
		hud_colony.set_tip("", Vector2.ZERO, true)
	if _road_ghost != null:
		_road_ghost.visible = false

func try_place() -> bool:
	if build_kind == "":
		return false
	if build_kind == Contract.ROAD:
		return _lay_road(ghost_tile, true)
	if map_view.visible and not map_view.can_place():
		hud.toast("Zoom the map in to place buildings")
		ui_sound("ui_deny")
		return false
	var err: String = my_placement_error(build_kind, ghost_tile.x, ghost_tile.y, build_lv)
	if err != "":
		hud.toast(refusal_words(err, "Can't build here: "))
		ui_sound("ui_deny")
		return false
	_enq(Commands.place(sim.tick, build_kind, ghost_tile.x, ghost_tile.y, build_lv))   # lv -1 = no "lv" key (as before)
	_last_place = ghost_tile
	_placed_tile = ghost_tile
	_placed_kind = build_kind
	ui_sound("ui_place")
	return true

## Lane sfx: a UI / build sound (game/audio/sfx.gd). View-only: no state, no RNG; silent when there is no Sfx node.
## db: added to the id's own level (lane mp-ux: the soft Q stow click).
func ui_sound(id: String, db := 0.0) -> void:
	if sfx != null:
		sfx.play(id, "", db)

func _update_ghost() -> void:
	if selection != null and selection.hides_ghost() and not map_view.visible:
		end_build()                   # lane orders: right click orders while people are selected
		return
	if build_kind == "" or title.visible or _modal() or hud_hidden:
		end_build()
		return
	var mp := _mouse_pos()
	var free_build: bool = build_mode != null and build_mode.is_active() and not map_view.visible   # lane buildmode
	if free_build and build_mode.over_ui(mp):
		end_build()                            # lane buildmode: no ghost over the docked picker
		return
	if not map_view.visible:
		var t := screen_to_tile(mp)
		if not free_build and (building_at(t) != 0 or _dist(t) > PLACE_REACH):   # Build mode: the whole zone, red over buildings
			end_build()
			return
	elif build_kind == Contract.ROAD:          # roads are laid in the world view (reach 8), not from the map
		end_build()
		return
	_update_ghost_at(mp)

func _update_ghost_at(mp: Vector2) -> void:
	if build_kind == Contract.ROAD:
		_update_road_ghost(mp)
		return
	var bd: Dictionary = Defs.bdef(build_kind)
	var size: Vector2i = hand_size()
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
	var err: String = my_placement_error(build_kind, ghost_tile.x, ghost_tile.y, build_lv)
	if map_view.visible and err == "" and not map_view.can_place():
		err = "zoom the map in to place"
	ghost_ok = err == ""
	if _placed_kind != "" and (_placed_kind != build_kind or ghost_tile != _placed_tile):
		_placed_kind = ""                # the mouse reached a new tile: errors count again
	elif _placed_kind != "" and err != "":
		# fs-int (b): the red "overlaps a building" here is the building just placed; say so instead.
		map_view.ghost = []
		colony_view.ghost_kind = ""
		hud_colony.set_tip("Placed %s. Move to place another." % (bd.name if build_lv < 0 else Contract.held_name(build_kind, build_lv)), mp, true, map_labels() + [_placed_rect(size)])
		return
	err = refusal_words(err)
	if map_view.visible:
		map_view.ghost = [build_kind, ghost_tile, ghost_ok]
	colony_view.ghost_kind = build_kind
	colony_view.ghost_lv = build_lv
	colony_view.ghost_tile = ghost_tile
	colony_view.ghost_ok = ghost_ok
	var text := ghost_price(build_kind, build_lv)
	if err != "":
		text += "\n" + err
	hud_colony.set_tip(text, mp, ghost_ok, map_labels())

## The line beside the building in hand: its name and price ("Outpost: 40 logs, 20 stone"), and under it why an
## outpost's price is not the usual one (stone-dry).
func ghost_price(kind: String, lv: int) -> String:
	if lv >= 0:
		return "%s: %s" % [Contract.held_name(kind, lv), ColonyHud.cost_text(Levels.cost(kind, lv))]
	var bd: Dictionary = Defs.bdef(kind)
	var why := Contract.price_why(sim, kind)
	return "%s: %s" % [bd.name, ColonyHud.cost_text(Contract.price(sim, kind, bd.cost))] + ("\n" + why if why != "" else "")

## nits-1224: the words drawn on the world now (waypoint pins, the bandit and army labels), screen px.
func map_labels() -> Array:
	if map_view.visible:
		return []
	var out: Array = army_view.cue_rects() if army_view != null else []
	if wp_markers != null:
		out.append_array(wp_markers.mark_rects())
	return out

## The building just placed, on screen: its "Placed" tip stands beside it (empty on the map).
func _placed_rect(size: Vector2i) -> Rect2:
	if map_view.visible:
		return Rect2()
	var px := float(Defs.TILE_PX) * zoom
	return Rect2(tile_to_screen(_placed_tile) - Vector2(px, px) * 0.5, Vector2(size) * px)

## The mouse is still on the thing just placed: only its tip shows there, not the land's own note too.
func on_just_placed() -> bool:
	return _placed_kind != "" and hud_colony.tip_rect().has_area()

# --- Road tool (Build item Contract.ROAD): left press/hold paves, right on a road takes it up ----------

## Why the road tool can't pave tile t ("" = it can). A read-only mirror of sim/industry.gd road(); the
## sim re-checks every command, this only keeps the ghost, the tip and the queue honest.
func road_error(t: Vector2i) -> String:
	var c = my_colony()
	if c == null:
		return "no colony here"
	var wet: String = MeView.swim_why(sim, me)
	if wet != "":
		return wet
	if not c.tech.rule_unlocked("roads"):
		return Contract.locked_text(sim, Contract.ROAD)
	if c.is_road(t.x, t.y):
		return "already a road (right click takes it up)"
	# v0.2.3 outposts: the same land rule as sim/industry.gd road(): home square or an own outpost claim, so the UI
	# never says OK where the sim says no (or the reverse).
	if not Outposts.in_land(c, t):
		return Outposts.E_TOO_FAR
	if not Defs.is_passable(sim.world.tile(t.x, t.y)) or sim.world.blocked.has(Defs.tkey(t.x, t.y)):
		return "blocked"
	if Industry.ROAD_COVER.has(sim.world.tile(t.x, t.y)):
		return "clear the %s first" % Industry.ROAD_COVER[sim.world.tile(t.x, t.y)]
	if int(c.stock[Defs.Res.STONE]) < Defs.ROAD_COST and int(c.stock[Defs.Res.CUT_STONE]) < Defs.ROAD_COST:
		return "out of stone for roads"
	return ""

## One road command for tile t (loud = toast why not). Remembers t as the drag's last tile either way.
func _lay_road(t: Vector2i, loud: bool) -> bool:
	_last_place = t
	var err := "lay roads in the world view" if map_view.visible else road_error(t)
	if err != "":
		if loud:
			hud.toast(refusal_words(err, "Can't lay road: "))
			ui_sound("ui_deny")
		return false
	_enq(Commands.road(sim.tick, t.x, t.y))
	ui_sound("ui_road")
	return true

## Holding left paves each new tile the cursor reaches (a fast drag fills the tiles it skipped).
func _hold_road() -> void:
	if _road_ghost == null or not _road_ghost.visible or ghost_tile == _last_place:
		return
	var from := _last_place
	_last_place = ghost_tile
	var dx := Defs.wrap_dx(ghost_tile.x, from.x)
	var dy := ghost_tile.y - from.y
	var steps := maxi(absi(dx), absi(dy))
	for i in range(1 if steps <= 2 * PLACE_REACH else steps, steps + 1):   # a stale start: just this tile
		var p := Vector2i(posmod(from.x + roundi(float(dx * i) / steps), Defs.WORLD_W), from.y + roundi(float(dy * i) / steps))
		if _dist(p) <= PLACE_REACH and road_error(p) == "":
			_enq(Commands.road(sim.tick, p.x, p.y))
			ui_sound("ui_road")             # Sfx's 40 ms same-id gap keeps a fast drag from machine-gunning

var _road_err := "-"
var _road_tip := ""

func _update_road_ghost(mp: Vector2) -> void:
	colony_view.ghost_kind = ""
	map_view.ghost = []
	if map_view.visible:
		ghost_ok = false
		return
	ghost_tile = screen_to_tile(mp)
	var err := road_error(ghost_tile)
	ghost_ok = err == ""
	if _road_ghost == null:
		_road_ghost = RoadGhost.new()
		_road_ghost.px = Defs.TILE_PX
		world_root.add_child(_road_ghost)
	_road_ghost.show_at(camera.position + (tile_to_screen(ghost_tile) - screen_center()) / float(zoom) - Vector2.ONE * (Defs.TILE_PX * 0.5), ghost_ok)
	err = refusal_words(err)
	if err != _road_err:                       # the tip text only changes with the reason
		_road_err = err
		_road_tip = "Road: %d stone a tile (cut stone when out)%s" % [Defs.ROAD_COST, "" if ghost_ok else "
" + err]
	hud_colony.set_tip(_road_tip, mp, ghost_ok)

## The road tool's ghost: one tile, green = can pave, red = can't (redraws only when that flips).
class RoadGhost extends Node2D:
	var ok := true
	var px := 32.0
	func show_at(p: Vector2, can: bool) -> void:
		position = p
		visible = true
		if can != ok:
			ok = can
			queue_redraw()
	func _draw() -> void:
		var r := Rect2(Vector2.ZERO, Vector2(px, px))
		draw_rect(r, Color(0.3, 1.0, 0.4, 0.22) if ok else Color(1.0, 0.25, 0.2, 0.35))
		draw_rect(r, Color(0.3, 1.0, 0.4) if ok else Color(1.0, 0.3, 0.2), false, 2.0)

## Outline the target under the cursor (within reach) and show crack stages while holding left.
func _update_target() -> void:
	if map_view.visible or title.visible or _modal() or hud_hidden:
		target.set_target(false)
		return
	if _left_mode == "decon" and _decon_id != 0:
		var b = my_building(_decon_id)
		if b != null:
			target.set_target(true, Vector2i(b.x, b.y), _lot_of(b), "decon", decon_t / DECON_HOLD_S)
			return
	var t := screen_to_tile(_mouse_pos())
	var d := _dist(t)
	var under := building_under(_mouse_pos())    # v0.2.4 wire: a tower's body under the cursor is its target
	var bid: int = under[0]
	if bid != 0 and _dist(under[1]) <= PLACE_REACH:
		var b = my_building(bid)
		if b != null:   # a wall piece (Colony.WALL_BLOCK) or another colony's site has no building of ours
			target.set_target(true, Vector2i(b.x, b.y), _lot_of(b), "use")
			return
	if my_hero_step(t, true) != "" and d <= break_reach() and not hero_away():   # lane hauling: trunks and piles too (v021-qol2: and stumps)
		var crack := -1.0
		if MeView.hero_gather(sim, me) == Defs.tkey(t.x, t.y):
			crack = sim.hero_work_frac() if me == 0 else sim.hero_work_frac_for(me)
		target.set_target(true, t, Vector2i.ONE, "break", crack)
		return
	target.set_target(false)

## v021-ownerflags (Owen 12-11): owner flags fly only on the selected building; O shows them on every building
## (families' flags, the public standard, empty families' grey flags) until pressed again. Never saved.
const OWNERS_ON_TOAST := "Owners view: every building shows who owns it (O to hide)"
const OWNERS_OFF_TOAST := "Owners view off: click a building to see who owns it"

func toggle_owners() -> void:
	if colony_view == null:
		return
	colony_view.owners_on = not colony_view.owners_on
	if hud != null:
		hud.toast(OWNERS_ON_TOAST if colony_view.owners_on else OWNERS_OFF_TOAST)

func select_building(id: int) -> void:
	selected_id = id
	colony_view.selected_id = id
	hud_colony.show_building(sim, id)

## Lane simp-a: a panel's next-step button ("Place dock") closes the panel and puts that kind in the hand.
func _on_panel_place(kind: String) -> void:
	deselect()
	set_hand(kind)

func deselect() -> void:
	selected_id = 0
	if colony_view != null:
		colony_view.selected_id = 0
	if hud_colony != null and hud_colony.panel != null:
		hud_colony.panel.visible = false

func request_cancel_selected() -> void:
	if selected_id != 0 and my_colony() != null:   # no town of mine on the planet I look at: nothing here is mine to cancel
		var keeps := ColonyHud.keeps_toast(sim, my_building(selected_id))   # lane v021-uipolish
		if keeps != "":
			hud.toast(keeps)
			return
		_enq(Commands.cancel(sim.tick, selected_id))
		ui_sound("ui_cancel")
		deselect()

func _on_workers_delta(d: int) -> void:
	var b = my_building(selected_id)
	if b == null:
		return
	# Lane cit-crew2: in a citizens world a public building's + / - is cit_staff (the count stays Owen's; free crew
	# fill the rest on their own), and + with no free crew member says so instead of doing nothing.
	var pub: bool = my_colony().cit_host != null and int(b.get("own", 0)) == 0
	var ty := "cit_staff" if pub else "workers"
	var n: int = b.workers
	if sim.net_out != null:   # MP-VIEW: multiplayer: stack on my commands still in the session (the pending mirror)
		n = _pend_value(ty, selected_id, n)
	else:
		for c in sim._queue:      # stack rapid clicks on top of still-queued changes
			if c.get("type") == ty and int(c.get("id")) == selected_id:
				n = int(c.get("n"))
	if pub and d > 0 and n >= b.workers:
		var why: String = HostColony.no_crew_reason(my_colony())
		if why != "":
			hud.toast(why)
	if pub:
		_enq({"type": "cit_staff", "tick": sim.tick, "id": selected_id, "n": n + d})
	else:
		_enq(Commands.set_workers(sim.tick, selected_id, n + d))
	_pend_note(ty, selected_id, n + d)

## The creature drawn under a screen point (within its sprite), or 0.
func creature_at(sp: Vector2) -> int:
	var best := 0
	var best_d := 16.0 * zoom                 # art px (32 px tiles): sprites are ~30 px tall
	for c in sim.creatures.list:
		var p := sub_to_screen(c.x, c.y) + Vector2(0, -10) * zoom
		var d := p.distance_to(sp)
		if d < best_d:
			if fog_hides_tile(Vector2i(floori(c.x / float(Defs.SUB)), floori(c.y / float(Defs.SUB)))):   # lane world-fog
				continue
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

## Hold left on a gatherable tile in reach: the hero works the tile under the cursor (sweeping works).
func _update_gather() -> void:
	if hero_away():
		_sent_gather = -1
		return
	var want := -1
	if _left_held and _left_mode == "gather" and not _modal() and move_override == null and not map_view.visible \
			and MeView.hero_down(sim, me) == 0 and not title.visible:
		var mt := screen_to_tile(_mouse_pos())
		if (sim.can_hero_gather(mt, _left_dig) if me == 0 else sim.can_hero_gather_for(mt, me, _left_dig)) \
				and _dist(mt) <= break_reach():
			want = Defs.tkey(mt.x, mt.y)   # lane v021-qol2: holding on after a tree falls leaves its stump standing
	var stale: bool = want >= 0 and MeView.hero_gather(sim, me) != want and sim.tick > _sent_gather_tick + 1
	if want != _sent_gather or stale:
		_sent_gather = want
		_sent_gather_tick = sim.tick
		var p := Defs.key_tile(want) if want >= 0 else Vector2i(-1, 0)
		_enq(Commands.gather(sim.tick, p.x, p.y, _left_dig and want >= 0 and Defs.DIG.has(sim.world.tile(p.x, p.y))))

# --- Waypoints (lane mapfog) ------------------------------------------------------------

func _add_waypoints() -> void:
	wp_dialog = WaypointDialog.new()
	add_child(wp_dialog)
	wp_markers = WaypointMarkers.new()
	wp_markers.main = self
	add_child(wp_markers)
	colony_view.wp_markers = wp_markers   # lane letters-int: hero name plates keep off the pins/labels
	if "wp_dialog" in map_view:
		map_view.wp_dialog = wp_dialog

func _wp_open() -> bool:
	return wp_dialog != null and wp_dialog.is_open()

## B: a new waypoint at the hero's tile (in the world and on the map).
func open_waypoint_here() -> void:
	if sim == null or sim.get("explore") == null:
		return
	_release_hands()
	var t: Vector2i = space_ui.view.tile() if hero_away() else my_hero_tile()
	wp_dialog.open_new(sim, t.x, t.y)

## Map right click on a waypoint mark: edit it. False when there is none (or no map support yet).
func _wp_edit_at(sp: Vector2) -> bool:
	if not map_view.has_method("waypoint_at"):
		return false
	var id: int = map_view.waypoint_at(sp)
	if id <= 0:
		return false
	wp_dialog.open_edit(sim, id)
	return true

## Map right click on empty ground with nothing in hand: the map view opens a new waypoint there.
func _wp_map_new(sp: Vector2) -> void:
	if map_view.has_method("waypoint_right_click"):
		map_view.waypoint_right_click(sp)

# --- Multiplayer (lane lockstep) ----------------------------------------------------------------------------------

## Title > Multiplayer > Host (the world picked under "Host a world"): play it, then open it to friends (the invite
## code shows on top, copied too).
## MP-UI hand-off 5: the session is made here, synchronously, and stays in `net` (the title binds it right after the
## emit); a failed start leaves `net` null.
func host_world(id: String) -> void:
	if not Session.mp_enabled():   # multiplayer is hidden unless the game runs with --mp
		return
	# Lane server-mode step 0: every failure says why on the page the player is looking at (the title until the
	# world opens, the game after), never a dead Continue button.
	_stop_other_server(id)   # lane prewarm
	var busy: String = Session.port_problem(host_port)
	if busy != "":
		_host_failed(_stopping_line(busy))
		return
	if not world_store.has_save(id):   # + New world: Create wrote only the meta; land it and save it first
		if world_store.world_meta(id).is_empty():
			_host_failed("That world is gone. Pick another one.")
			return
		var serr := _land_new_world(id)
		if load_error != "":   # (another process has it: nothing landed)
			_host_failed(load_error)
			return
		if serr != "":
			_host_back_to_title()
			_host_failed("Could not save the new world (%s), so it was not hosted." % serr)
			return
	elif not play_world(id):
		_host_failed("Could not open this world: %s" % load_error)
		return
	_net_close()
	net = Session.new()
	net.players_path = "user://mp/players_%s.json" % id
	net.mp_path = world_store.world_dir(id) + "mp.json"   # lane server-mode: next to the world's save (= title's check)
	if mp_key != "":
		net.key_override = mp_key
	add_child(net)
	net.attached.connect(_net_attached)
	# MP-UI hand-off 2: the host's civilization from the title's names page (else the default for the saved name).
	net.my_civ = title.host_civ if title.host_civ != "" else Session.default_civ(Session.saved_name("Host"))
	# MP-UI hand-off 3: the PvP choice. main keeps it. The session's PvP is the world's own lobby setting (mp.json,
	# Session.pvp() / set_pvp(), v0.2.0). The title's row starts at the selected world's saved setting, so hosting
	# saves the row's choice with the world: set_pvp writes mp.json and grants the WORLD "pvp" command only on a change.
	host_pvp = bool(title.host_pvp)
	net.world_name = planet_name   # lane v021-names: the host's meta name (_enter_world set it), sent in every welcome
	var err: String = net.start_host(uni, Session.saved_name("Host"), host_port)
	if err != "":
		_net_close()
		_host_failed("Could not host: " + err)
		return
	net.set_pvp(host_pvp)
	Contract.bind_net(net)   # MP-UI hand-off 6: the host's session is MY session at once (the title binds it too)
	DisplayServer.clipboard_set(net.code)
	hud.toast("Hosting. Invite code %s (copied)" % net.code)

## Lane server-mode step 0: a hosting failure, said where the player looks: on the title page (names or
## Multiplayer) while the title is up, else a long toast over the world.
func _host_failed(why: String) -> void:
	print("Project Colony: could not host: " + why)
	if not playing and title != null and title.visible and title.has_method("host_status"):
		title.host_status(why)
		return
	hud.toast(why)
	if "_toast_until" in hud:
		hud._toast_until = Time.get_ticks_msec() + LOAD_NOTE_MS

## A just-landed world could not be saved: leave it (nothing to save) for the title's Multiplayer page.
func _host_back_to_title() -> void:
	playing = false
	world_id = ""
	_unlock_world()   # lane sm2-lock
	chunks.far_close()
	title.open()
	title.show_page("multiplayer")

## Lane server-mode: Title > Multiplayer > Host as a server: start this world in its own headless process (no window, no
## colony of its own: game/server_main.gd) and join it on 127.0.0.1 with this install's key, which plays colony 0 there
## as the server's admin. Lane sm2-lock: closing this game while it plays there as admin stops that server (saved);
## a server outlives a killed game, and the next Host as a server of that world finds its lock and joins it instead of
## starting a second one. While it starts, the join is retried every SERVER_RETRY_MS for SERVER_JOIN_MS; every failure
## is said on the Host column.
const SERVER_JOIN_MS := 20000
const SERVER_RETRY_MS := 500

func run_server(id: String) -> void:
	if not Session.mp_enabled():
		return
	if _srv_pid != 0:   # one is starting already (Continue pressed again): keep waiting for it
		title.host_status("Starting the server...")
		return
	_stop_other_server(id)   # lane prewarm
	var held: Dictionary = WorldLock.holder(world_store.world_dir(id))   # lane sm2-lock
	if String(held.get("kind", "")) == "server":   # it runs already (a game that started it was closed or killed): join it
		_srv_pid = int(held.get("pid", 0))
		_srv_port = int(held.get("port", 0))
		_srv_until = Time.get_ticks_msec() + SERVER_JOIN_MS
		print("Project Colony: world '%s' already runs as a server (process %d, port %d): joining it" % [id, _srv_pid, _srv_port])
		title.host_status("Joining the server on port %d..." % _srv_port)
		_server_join()
		_server_watch_on()
		return
	if not held.is_empty():
		_host_failed(busy_line(held))
		return
	var busy: String = Session.port_problem(host_port)
	if busy != "":
		_host_failed(_stopping_line(busy))
		return
	if world_store.world_meta(id).is_empty():
		_host_failed("That world is gone. Pick another one.")
		return
	var pname: String = Session.saved_name("Host")
	var civ: String = title.host_civ if title.host_civ != "" else Session.default_civ(pname)
	var args: Array = server_args(id, pname, civ, host_port, Session.profile(), OS.has_feature("template"),
		ProjectSettings.globalize_path("res://"))
	var exe := OS.get_executable_path()
	var pid: int = int(server_spawn.call(exe, args)) if server_spawn.is_valid() else OS.create_process(exe, args, false)
	if pid <= 0:
		_host_failed("Could not start the server.")
		return
	print("Project Colony: started a server for world '%s' (process %d, port %d)" % [id, pid, host_port])
	_srv_pid = pid
	_srv_own = pid      # lane sm2-lock
	_srv_port = host_port
	_srv_own_port = host_port   # lane prewarm
	_srv_own_world = id
	_srv_until = Time.get_ticks_msec() + SERVER_JOIN_MS
	title.host_status("Starting the server...")
	_server_join()
	_server_watch_on()

## The server process's arguments (the editor binary also needs the project's path; an exported game has it built in).
## The --profile of this copy goes along, so the server's host key is this copy's key (= colony 0 there).
static func server_args(id: String, pname: String, civ: String, port: int, profile: int, exported: bool, res_path: String) -> Array:
	var a: Array = [] if exported else ["--path", res_path.trim_suffix("/")]
	a.append_array(["--headless", "--", "--server", id, "--name=" + pname, "--civ=" + civ, "--port=%d" % port])
	if profile > 1:
		a.append("--profile=%d" % profile)
	return a

## Lane sm2-lock: why this game will not open a world another process has (held: its live WorldLock).
static func busy_line(held: Dictionary) -> String:
	if String(held.get("kind", "")) == "server":
		return "This world is running as a server (port %d). Join it instead, or stop that server first." % int(held.get("port", 0))
	return "This world is open in another Project Colony (process %d). Leave it there first." % int(held.get("pid", 0))

## Lane sm2-lock: hold world <id>'s folder while this game has it open ("" = no world: a joined one, a dev game).
func _lock_world(id: String) -> void:
	if _lock_id != id:
		_unlock_world()
	if id == "" or world_store == null:
		return
	_lock_id = id
	var held: Dictionary = WorldLock.take(world_store.world_dir(id), "game")
	if not held.is_empty():   # (play_world and _land_new_world took it already: never)
		print("Project Colony: world '%s' is also held by process %d" % [id, int(held.get("pid", 0))])

func _unlock_world() -> void:
	if _lock_id != "" and world_store != null:
		WorldLock.release(world_store.world_dir(_lock_id), "game")
	_lock_id = ""

func _server_watch_on() -> void:
	var tree := get_tree()
	if tree != null and not tree.process_frame.is_connected(_server_watch):
		tree.process_frame.connect(_server_watch)

## The server being joined still runs: our own child (OS.is_process_running knows only children), else ask the OS.
func _srv_running() -> bool:
	return OS.is_process_running(_srv_pid) if _srv_pid == _srv_own else WorldLock.alive(_srv_pid)

## Lane sm2-lock: the window closes. Let the world go; as the admin of the server this game started, stop that server
## (it saves, refuses everyone with "The server was stopped." and exits 0) and quit once the stop went out.
func _leave_on_close() -> void:
	if is_inside_tree() and mp_confirm != null and mp_confirm.is_open():
		_hold_quit()   # (asking already: the answer quits)
		return
	if is_inside_tree() and _ask_server_quit():   # v021-mp-menu: Stop it / Keep it running (the answer quits)
		_hold_quit()
		return
	_unlock_world()
	if not is_inside_tree():
		return
	if _stop_own_server():
		_hold_quit()
		_quit_after_stop()
	elif _stop_own_server_later():   # lane prewarm: Save & Quit to Title closed that session; a short one asks
		_hold_quit()
		_quit_when_stopped = true

## The close notification reaches nodes before the tree's own quit: hold it while the stop goes out.
func _hold_quit() -> void:
	if not game_quit.is_valid():
		get_tree().set_auto_accept_quit(false)

func _game_quit() -> void:
	if game_quit.is_valid():
		game_quit.call()
	elif is_inside_tree():
		get_tree().quit()

## Ask the server this game started to stop, if this game plays there as its admin now. True = asked (and flushed).
## Never a server it only joined (found by its lock, or a friend's).
func _stop_own_server() -> bool:
	if net == null or String(net.role) != "client" or _srv_own == 0 or _srv_in == 0 or net.get_instance_id() != _srv_in:
		return false
	if not net.has_method("stop_server") or not bool(net.is_admin()) or String(net.stop_server()) != "":
		return false
	var ws = net.get("_ws")
	if ws != null:
		ws.poll()   # send the ask now
	print("Project Colony: asked the server this game started (process %d) to stop" % _srv_own)
	return true

const STOP_QUIT_MS := 1000

## At least 2 frames (the session polls the ask out), then until the server closes us, at most STOP_QUIT_MS.
func _quit_after_stop() -> void:
	var until := Time.get_ticks_msec() + STOP_QUIT_MS
	var frames := 0
	while frames < 2 or (net != null and Time.get_ticks_msec() < until):
		await get_tree().process_frame
		frames += 1
	_game_quit()

## Lane prewarm: the server this game started may outlive its session. Save & Quit to Title closes that session
## (net = null), so neither a window close from the title nor another world could stop it, and it kept running (it
## holds the world and the port). Here a short extra session joins it once more, as its admin (this install's key =
## colony 0 there), only to ask it to stop; the server saves, refuses everyone and exits 0. Never a server this game
## only joined (found by its lock, a friend's). True = a stop is under way (_stop_watch ends it).
const STOP_JOIN_MS := 4000

func _stop_own_server_later() -> bool:
	if _stopper != null and is_instance_valid(_stopper):
		return true
	if _srv_own == 0 or _srv_own_port <= 0:
		return false
	if net != null and _srv_in != 0 and net.get_instance_id() == _srv_in:
		return false   # still on it: _stop_own_server asks through that session
	if not server_spawn.is_valid() and not OS.is_process_running(_srv_own):
		_srv_own = 0   # (it is gone already)
		return false
	return _start_stopper(_srv_own_port, true, "")

## v021-mp-menu: the stopper for the server on <port> (own = the one this game started; world = the title's Stop
## server asked: its line and Running tag follow it). Only its admin (this install's key = colony 0) can stop it.
func _start_stopper(port: int, own: bool, world: String) -> bool:
	if _stopper != null and is_instance_valid(_stopper):
		return true
	if port <= 0:
		return false
	_stop_own_target = own
	_stop_world = world
	var s = Session.new()
	if mp_key != "":
		s.key_override = mp_key
	s.log_lines = false
	add_child(s)
	_stop_ended = false
	_stop_asked = false
	s.ended.connect(func(_why: String) -> void: _stop_ended = true)
	var err: String = s.start_join("ws://127.0.0.1:%d" % port, "", Session.saved_name("Host"), "")
	if err != "":
		print("Project Colony: could not reach the server on port %d: %s" % [port, err])
		s.queue_free()
		return false
	_stopper = s
	_stop_until = Time.get_ticks_msec() + STOP_JOIN_MS
	print("Project Colony: stopping the server on port %d%s" % [port, " (started by this game, process %d)" % _srv_own if own else ""])
	var tree := get_tree()
	if tree != null and not tree.process_frame.is_connected(_stop_watch):
		tree.process_frame.connect(_stop_watch)
	return true

## Each frame while the stopper runs: ask once it is the admin there; done when the server closed it, or on time.
func _stop_watch() -> void:
	var s = _stopper
	var live: bool = s != null and is_instance_valid(s) and not _stop_ended and Time.get_ticks_msec() < _stop_until
	if live and not _stop_asked and bool(s.is_admin()) and String(s.stop_server()) == "":
		_stop_asked = true
		var ws = s.get("_ws")
		if ws != null:
			ws.poll()   # send the ask now
		print("Project Colony: asked the server to stop")
		if _stop_own_target:
			_srv_own = 0
			_srv_own_port = 0
			_srv_own_world = ""
		_stop_until = mini(_stop_until, Time.get_ticks_msec() + STOP_QUIT_MS)   # then until it closes us
	if live:
		return
	if not _stop_asked:
		print("Project Colony: the server did not take the stop")
	var tree := get_tree()
	if tree != null and tree.process_frame.is_connected(_stop_watch):
		tree.process_frame.disconnect(_stop_watch)
	if s != null and is_instance_valid(s):
		s.close()
		s.queue_free()
	_stopper = null
	if _quit_when_stopped:
		_quit_when_stopped = false
		_game_quit()
	elif _stop_world != "":
		var w := _stop_world
		_stop_world = ""
		if title != null and not _stop_asked:
			title.host_status(NOT_STOPPED)
			title.refresh_hosts()
		elif title != null:
			_server_gone_then(w, func(gone: bool) -> void:
				title.refresh_hosts()
				title.host_status("Server stopped." if gone else "The server is still saving. Check again in a moment."))

## Another world starts (played, landed, hosted, run as a server, joined): the server this game started for an
## earlier world is stopped (the same world is joined again instead: run_server finds it by its lock).
func _stop_other_server(id: String, url := "") -> void:
	if _srv_own == 0 or (id != "" and id == _srv_own_world):
		return
	if url != "" and (url.ends_with("127.0.0.1:%d" % _srv_own_port) or url.ends_with("localhost:%d" % _srv_own_port)):
		return   # (joining it)
	_stop_own_server_later()

# --- v021-mp-menu: Stop server (title), Stop server & Leave (pause menu), the quit questions ---------------------------

const NOT_STOPPED := "That server did not stop. Only the PC that started it can stop it."
const SERVER_GONE_MS := 8000

func _wire_mp_menu() -> void:
	title.quit_pressed.connect(_title_quit)
	if title.has_signal("stop_server"):
		title.stop_server.connect(stop_server_world)
	mp_confirm = MpConfirm.new()
	add_child(mp_confirm)
	hud.menu_role = menu_role
	hud.quit_guard = _quit_guard
	hud.stop_and_leave.connect(stop_and_leave)

## Who I am in the world now (the pause menu's labels): "sp" (no session), "host" (hosting: Save & Quit closes it for
## everyone), "admin" (colony 0 on a server: it runs on when I leave) or "guest".
func menu_role() -> String:
	if net == null:
		return "sp"
	if String(net.role) == "host":
		return "host"
	if net.has_method("server_mode") and bool(net.server_mode()) and bool(net.is_admin()):
		return "admin"
	return "guest"

## Hosting: the other players online now (the host's Save & Quit asks first when there are any).
func quit_players() -> int:
	if net == null or String(net.role) != "host" or not net.has_method("players_info"):
		return 0
	var n := 0
	for p in net.players_info():
		if bool(p.get("online", false)) and not bool(p.get("me", false)):
			n += 1
	return n

## The pause menu's Save & Quit, hosting with others in: ask first. True = asked (the menu stays open under it).
func _quit_guard() -> bool:
	var n := quit_players()
	if n <= 0 or mp_confirm == null:
		return false
	var leave := func() -> void:
		hud.close_menu()
		hud.quit_to_title.emit()
	mp_confirm.ask(("1 player is in this world." if n == 1 else "%d players are in this world." % n),
		"Quitting saves and closes it for everyone.", "Save & Quit", "Cancel", leave, Callable())
	return true

## Pause menu (the admin of a server): Stop server & Leave. The server saves, tells everyone "The server was
## stopped." and exits; I leave without a "why" line (I chose it).
func stop_and_leave() -> void:
	if net == null or menu_role() != "admin":
		quit_to_title()
		return
	var s = net
	if s.ended.is_connected(_net_ended):
		s.ended.disconnect(_net_ended)
	var err := String(s.stop_server())
	if err != "":
		s.ended.connect(_net_ended)
		hud.toast(err)
		return
	var ws = s.get("_ws")
	if ws != null:
		ws.poll()   # send the ask now
	var own: bool = _srv_in != 0 and s.get_instance_id() == _srv_in
	var w := _srv_own_world if own else ""
	print("Project Colony: Stop server & Leave: asked the server to stop")
	if own:
		_srv_own = 0
		_srv_own_port = 0
		_srv_own_world = ""
	var until := Time.get_ticks_msec() + STOP_QUIT_MS
	var frames := 0
	while is_inside_tree() and (frames < 2 or (is_instance_valid(s) and not bool(s.get("_ended")) and Time.get_ticks_msec() < until)):
		await get_tree().process_frame
		frames += 1
	if net == s:
		quit_to_title()
	if w != "":
		_server_gone_then(w, func(_gone: bool) -> void: title.refresh_hosts())

## Title > Multiplayer > a Running world > Stop server: a short session asks that server to stop (as its admin).
func stop_server_world(id: String) -> void:
	var held: Dictionary = WorldLock.holder(world_store.world_dir(id))
	if String(held.get("kind", "")) != "server":
		title.refresh_hosts()
		title.host_status("That server is not running any more.")
		return
	if _stopper != null and is_instance_valid(_stopper):
		title.host_status("Stopping a server already. Try again in a moment.")
		return
	var own: bool = _srv_own != 0 and int(held.get("pid", 0)) == _srv_own
	if not _start_stopper(int(held.get("port", 0)), own, id):
		title.host_status("Could not reach that server to stop it.")
		return
	title.host_status("Stopping the server...")

## Then-callback once world <id> is no longer held by a server (it saved and let go), or after SERVER_GONE_MS.
func _server_gone_then(id: String, then: Callable) -> void:
	var until := Time.get_ticks_msec() + SERVER_GONE_MS
	var gone := false
	while is_inside_tree():
		gone = not WorldLock.still_serves(world_store.world_dir(id))
		if gone or Time.get_ticks_msec() >= until:
			break
		await get_tree().create_timer(0.25).timeout
	if is_inside_tree() and then.is_valid():
		then.call(gone)

## The server this game started runs now (not being stopped already).
func _own_server_running() -> bool:
	if _srv_own == 0 or (_stopper != null and is_instance_valid(_stopper)):
		return false
	return server_spawn.is_valid() or OS.is_process_running(_srv_own)

## Title > Quit.
func _title_quit() -> void:
	if not _ask_server_quit():
		_game_quit()

## Quitting (the title's Quit, the window's close) while the server this game started runs: never leave it running
## hidden without asking. True = asked; the answer quits ([Stop it] / [Keep it running]); Esc stays.
func _ask_server_quit() -> bool:
	if mp_confirm == null or not _own_server_running():
		return false
	var nm := String(world_store.world_meta(_srv_own_world).get("name", "")) if world_store != null else ""
	mp_confirm.ask("%s is still running as a server" % (nm if nm != "" else "Your world"),
		"Friends can keep playing in it after you quit. Stop it (it saves first), or keep it running?",
		"Stop it", "Keep it running", _quit_stopping, _quit_keeping, _quit_cancel)
	return true

func _quit_stopping() -> void:
	_unlock_world()
	if _stop_own_server():
		_quit_after_stop()
	elif _stop_own_server_later():
		_quit_when_stopped = true
	else:
		_game_quit()

func _quit_keeping() -> void:
	_unlock_world()
	print("Project Colony: quit, the server this game started (process %d) keeps running" % _srv_own)
	_game_quit()

func _quit_cancel() -> void:
	if not game_quit.is_valid() and is_inside_tree():
		get_tree().set_auto_accept_quit(true)   # (a window close held the quit for the question)

## Hosting while our old server still lets its port go: say so instead of only "port busy".
func _stopping_line(busy: String) -> String:
	if _stopper != null and is_instance_valid(_stopper):
		return "Stopping the server you started for your other world. Try again in a moment."
	return busy

## One try at joining the server (no invite code: this install's key is known there).
func _server_join() -> void:
	_net_close()
	net = Session.new()
	if mp_key != "":
		net.key_override = mp_key
	add_child(net)
	net.attached.connect(_server_attached)
	net.ended.connect(_server_ended)
	net.status.connect(_server_status)
	var pname: String = Session.saved_name("Host")
	var civ: String = title.host_civ if title.host_civ != "" else Session.default_civ(pname)
	var err: String = net.start_join("ws://127.0.0.1:%d" % (_srv_port if _srv_port > 0 else host_port), "", pname, civ)
	if err != "":
		_server_gave_up("Could not join the server: " + err)

## The session's lines once it reached the server (before that every try would flash "Could not reach").
func _server_status(t: String) -> void:
	if net != null and bool(net.get("_hello_sent")):
		title.host_status(t)

func _server_attached(s, first: bool) -> void:
	if first and net != null:   # in: from here on it is a normal joined world (_net_attached / _net_ended)
		_srv_in = net.get_instance_id() if _srv_pid == _srv_own else 0   # lane sm2-lock: on the server we started
		_srv_pid = 0
		_server_unwatch()
		net.attached.disconnect(_server_attached)
		net.ended.disconnect(_server_ended)
		net.status.disconnect(_server_status)
		net.attached.connect(_net_attached)
		net.ended.connect(_net_ended)
		title.host_status("")
	_net_attached(s, first)

func _server_ended(why: String) -> void:
	var reached: bool = net != null and bool(net.get("_hello_sent"))
	_net_close()
	if _srv_pid == 0:
		return
	if reached:   # the server answered and said no (or went away while we joined)
		_server_gave_up(why)
	elif not (server_spawn.is_valid() or _srv_running()):
		_server_gave_up("The server stopped before it opened. Another Project Colony may be using this world, or it could not be loaded.")
	elif Time.get_ticks_msec() >= _srv_until:
		_server_gave_up("The server did not open within %d seconds." % (SERVER_JOIN_MS / 1000))
	else:
		_srv_retry_at = Time.get_ticks_msec() + SERVER_RETRY_MS   # still starting: _server_watch tries again

func _server_gave_up(why: String) -> void:
	_srv_pid = 0
	_server_unwatch()
	_net_close()
	_host_failed(why)

## Every frame while a Host as a server join is pending: the next try once due; give up if the player left the page.
func _server_watch() -> void:
	if _srv_pid == 0 or playing:
		_server_unwatch()
		return
	if title.visible and not (title.current_page() in JOIN_PAGES):   # (the server runs on; only this join stops)
		_srv_pid = 0
		_server_unwatch()
		_net_close()
		return
	if net == null and Time.get_ticks_msec() >= _srv_retry_at:
		_server_join()

func _server_unwatch() -> void:
	var tree := get_tree()
	if tree != null and tree.process_frame.is_connected(_server_watch):
		tree.process_frame.disconnect(_server_watch)

## Title > Multiplayer > "Join a friend" > Join: connect with the invite code; the world arrives from the host.
func join_world(code: String, name: String) -> void:
	if not Session.mp_enabled():
		return
	_stop_other_server("", Session.url_from_args())   # lane prewarm
	_net_close()
	net = Session.new()
	add_child(net)
	net.attached.connect(_net_attached)
	net.ended.connect(_net_ended)
	net.status.connect(func(t: String): title.join_status(t))
	var claim: String = title.claim_text() if title != null and title.has_method("claim_text") else ""   # Move to new PC
	var err: String = net.start_join(Session.url_from_args(), code, name, "", claim)
	if err != "":
		title.join_status(err)
		_net_close()
		return
	if name != TitleMenu.PLACEHOLDER_NAME:   # MP-UI hand-off 4: the title's stand-in name is never saved as mine
		Session.save_name(name)
	_watch_join()                            # MP-UI hand-off 8: Back off the Multiplayer page gives this join up

## A world from the session: the first one (we joined) or a re-load after someone else joined (same view).
func _net_attached(s, first: bool) -> void:
	Contract.bind_net(net)        # MP-UI hand-off 6: MY pid for the UI even if the title is gone (idempotent)
	var t0 := Time.get_ticks_usec()   # v021-drop (diagnostics): where a slow re-attach spends its time (_att_mark)
	if civ_desk != null:
		civ_desk.close()          # civs-c2: the session's own desk takes over
	var own: bool = net != null and net.ls != null and net.ls.sim == s
	_attach(net.ls.uni if own else s, true, not first)   # MP-VIEW: a re-attach (after a join) keeps the view
	if letters_ui == null:        # lane letters-ui: letters exist in multiplayer only
		letters_ui = LettersUI.new()
		add_child(letters_ui)
	letters_ui.attach(self, net)
	_att_mark("letters")
	if not first and net != null and Time.get_ticks_usec() - t0 >= 200000:
		net._log("view re-attach steps (ms): %s; frames drawn %d, prewarm %s" % [", ".join(PackedStringArray(_att_steps)),
			Engine.get_frames_drawn(), str(get_children().any(func(c): return c is Prewarm))])
	if first:
		_enter_world("", {"planet_name": net.world_title() if net != null and net.has_method("world_title") else ""})   # lane v021-names: the host's name
		if net != null and net.role == "client" and not settings.join_told:   # first-hour job 6: once, before he walks to a friend to build
			settings.join_told = true
			settings.save_cfg()
			hud.toast("Joined %s. %s" % [planet_name, land_rule()], [], 8000)
		else:
			hud.toast("Joined %s" % planet_name)

func _net_ended(why: String) -> void:
	if playing:
		quit_to_title()                        # (closes the session; a guest saves nothing)
	_net_close()
	title.show_page("join")
	title.join_status(why)

func _net_close() -> void:
	if letters_ui != null:   # lane letters-ui: no session = no letters UI (button, key, panels all off)
		letters_ui.detach()
	if net != null:
		net.close()
		net.queue_free()
		net = null
		Contract.unbind_net()   # MP-UI hand-off 7: no session = MY pid 0 again (session end, quit to title, a failed start)

## MP-UI hand-off 8: a join still waiting for its world is given up when the title leaves the Multiplayer page (its
## Back button or Esc; the page's Names step is still the join). title.back() only closes it from the Names page, so
## main watches: connected only while a client join is pending (never in single player), a few field reads a frame,
## and it disconnects itself once the world opens or the session is gone.
const JOIN_PAGES := ["multiplayer", "names"]

func _watch_join() -> void:
	var tree := get_tree()
	if tree != null and not tree.process_frame.is_connected(_join_watch):
		tree.process_frame.connect(_join_watch)

func _join_watch() -> void:
	if net == null or playing:
		_unwatch_join()
		return
	if String(net.role) != "client":   # the title's Names Back closed it (role ""): free it too
		_unwatch_join()
		_net_close()
		return
	if title.visible and not (title.current_page() in JOIN_PAGES):
		_unwatch_join()
		_net_close()

func _unwatch_join() -> void:
	var tree := get_tree()
	if tree != null and tree.process_frame.is_connected(_join_watch):
		tree.process_frame.disconnect(_join_watch)

# --- army-ui (v0.2.0): the Army screen, the squad chips and the army map overlays ------------------------------
# Every army action is a command through _enqueue_ui_command (never a write to the sim). Hooks elsewhere, one line
# each, tagged "army-ui": _army_ui_init (screens setup), _army_ui_attach (_attach), army_overlay first in
# _unhandled_input / _map_input, _army_ui_digit (_screen_key), _army_ui_escape (escape), _modal, _process (F1).

func _army_ui_init() -> void:
	army_screen = preload("res://ui/army_screen.gd").new()
	add_child(army_screen)
	army_screen.command.connect(_enqueue_ui_command)
	army_screen.place.connect(_army_ui_place)
	army_screen.make_peace.connect(_army_ui_peace)
	army_screen.select_squads.connect(func(ids: Array): squad_chips.set_selection(ids))
	army_screen.show_town.connect(func(sid: int): army_overlay.town.open(sid))   # war-l6
	army_screen.root.visibility_changed.connect(func(): hud.status_off("army_screen", army_screen.root.visible))
	squad_chips = preload("res://ui/squad_chips.gd").new()
	add_child(squad_chips)
	squad_chips.under(hud_colony.panel)
	squad_chips.command.connect(_enqueue_ui_command)
	squad_chips.changed.connect(_army_ui_changed)
	squad_chips.look_at.connect(_army_ui_look)
	squad_chips.above.append(hud_survival.hp_bar)    # the strip sits over the hero's bars, not on them
	squad_chips.above.append(hud_survival.breath_bar) # nor on Breath, when it stands above Health
	squad_chips.above.append(hud_colony.pack_box)
	squad_chips.above.append(hud_survival.ko_label)   # play-fix: nor on "Knocked out: back at base in N s" above them
	squad_chips.name_line = hud_colony.menu_bar.item_name   # fs-int (c): never over the hand's name line
	var keys := map_view.find_child("MapKeys", true, false) as Control
	if keys != null:
		squad_chips.beside.append(keys)               # and left of the map's key card
		squad_chips.beside.append(map_view._keys_btn)   # reach-3: or of the button it is folded to
	squad_chips.beside.append(hud_colony.panel)       # and of the building panel (a launch pad's reaches down to the strip)
	hud.army_banner = preload("res://ui/army_banner.gd").new()   # "Kaekhe's army is here: 14 soldiers" [Show]
	hud.army_banner.hud = hud
	hud.army_banner.sim_fn = func(): return sim if playing else null
	hud.army_banner.me_fn = func(): return me
	hud.army_banner.show_army.connect(show_army)
	hud.root.add_child(hud.army_banner)
	army_overlay = preload("res://ui/map_overlays.gd").new()
	add_child(army_overlay)
	army_overlay.command.connect(_enqueue_ui_command)
	_watch_small_window()
	_army_ui_attach(sim, false)   # the boot world (--no-title, tools) never goes through _attach

## A new world drops the squad selection, the placement tool and the screen; a re-attach (keep) only re-points them.
func _army_ui_attach(s, keep: bool) -> void:
	army_screen.sim = s
	if keep:
		squad_chips.sim = s
		army_overlay.repoint(s)
		return
	if army_screen.is_open():
		army_screen.close()
	squad_chips.setup(s, me)
	army_overlay.setup(self, squad_chips, s, me)

## 1-9 while the map is open pick my squads (when I own that many); otherwise they stay the menu keys.
func _army_ui_digit(n: int, shift: bool) -> bool:
	return map_view.visible and not hud.menu_open() and not _modal() and squad_chips.key_digit(n, shift)

func _army_ui_escape() -> bool:
	if army_screen.is_open():
		army_screen.close()
		return true
	return army_overlay.escape()

## The Army screen's Place: the overlay's placement tool takes over (the building in hand goes away).
func _army_ui_place(kind: String) -> void:
	if Defs.is_modern_kind(kind):        # lane v021-simp-build: Army's "Place arms workshop": an ordinary building, held
		set_hand(kind)
		return
	if build_kind != "":
		set_hand("")
	army_overlay.start_place(kind)

## Squads selected: the colonist selection lets go (right-click is the squads' now); the Army screen marks them.
func _army_ui_changed(ids: PackedInt32Array) -> void:
	if not ids.is_empty() and selection != null:
		selection.clear()
	army_screen.set_selected(Array(ids))

## The Raids tab's "Make peace": the desk at that civilization, with the offer of peace filled in.
func _army_ui_peace(cid: int) -> void:
	army_screen.close()
	open_diplomacy(cid)
	preload("res://ui/diplo/peace_letter.gd").open(civ_desk if net == null else (letters_ui.desk if letters_ui != null else null), cid)

func _army_ui_look(tx: float, ty: float) -> void:
	if map_view.visible:
		map_view.center_on(tx, ty)
	elif command != null:
		command.centre_on(Vector2(tx, ty) * Defs.TILE_PX)
