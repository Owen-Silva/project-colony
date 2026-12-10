extends Node
## Multiplayer view screenshots (lane mp-view-d): run windowed with
##   <godot> --path . --seed=11 --resolution 1280x720 --mp-players=2 --me=K --mp-shots=DIR
## main.gd adds this node (like tools/game_shots.gd on --game-shots). Builds a small colony for EVERY player
## through the sim's command path (player K's commands carry "by" = K, cheats the "pid" arg: what a lockstep
## bundle would deliver), parks the other heroes a few tiles from mine, then saves DIR/mp_me<K>_<name>.png:
##   hero_2x       my hero at 2x with the other hero(es) in view
##   colonies_1x   my hero halfway to the nearest other colony at 1x
##   colonies_05x  the same spot at 0.5x (both colonies on screen)
##   map           the M map open
##   hud_720       the HUD at 1280x720 with one of my buildings selected
## One "MPVIEW SHOT <path>" line per file, then "MPVIEW SHOTS done", then quits.
## Every shot is taken with an empty hand and the cursor parked off screen (no ghost, tip or hover outline).

const Defs = preload("res://sim/defs.gd")
const Bench = preload("res://game/bench.gd")
const Commands = preload("res://sim/commands.gd")
const MeView = preload("res://game/me_view.gd")

const FAR_CURSOR := Vector2(-4000, -4000)
const KINDS := ["storage", "shelter", "house", "campfire", "sawmill", "mill", "farm", "woodcutter", "forager"]
const COLONISTS := 6

var main
var out_dir := ""
var me := 0                    # my pid: main.me (lane M sets it from net.my_pid or --me=K)

func _ready() -> void:
	DirAccess.make_dir_recursive_absolute(out_dir)
	get_viewport().gui_disable_input = true      # no hover tooltips from wherever the OS cursor sits
	_run.call_deferred()

func _run() -> void:
	var sim = main.sim
	Bench._add_players(sim, clampi(Bench._flag("mp-players").to_int(), 0, 6))   # no-op after main's own hook
	if "me" in main:
		me = int(main.me)
	var n: int = sim.players.size()
	if n < 2:
		print("MPVIEW SHOTS warning: one player only (no --mp-players, or main.gd without lane M's hook); shooting anyway")
	main.mouse_override = FAR_CURSOR
	main.set_hand("")
	var ids := {}
	for p in sim.players:
		var got: Dictionary = Bench.build_colony(sim, COLONISTS, p.pid, KINDS)
		if p.pid == me:
			ids = got
	var homes := []
	for p in sim.players:
		homes.append(p.colony.home)
	print("MPVIEW SHOTS: players=%d me=%d homes=%s" % [n, me, str(homes)])
	var mine: Vector2i = homes[me] if me < n else homes[0]
	var spot := mine + Vector2i(1, 4)
	_tp(spot, me)
	var k := 0
	for p in sim.players:            # the other heroes: a few tiles east of mine, one row apart
		if p.pid != me:
			_tp(spot + Vector2i(5, k * 2 - 1), p.pid)
			k += 1
	sim.day_time = Defs.NIGHT_START / 2
	await _wait(5.0)
	await _shot("hero_2x", 2.0)
	if n > 1:                        # halfway to the nearest other colony (wrap-aware), so both are on screen
		var best := Vector2i.ZERO
		var best_d := 1 << 30
		for i in n:
			if i == me:
				continue
			var d := Vector2i(_wrap_dx(homes[i].x - mine.x), homes[i].y - mine.y)
			if absi(d.x) + absi(d.y) < best_d:
				best_d = absi(d.x) + absi(d.y)
				best = d
		_tp(mine + best / 2 + Vector2i(0, 3), me)
		await _wait(2.0)
	await _shot("colonies_1x", 1.0)
	await _shot("colonies_05x", 0.5)
	_tp(spot, me)
	await _wait(1.5)
	main.open_map()
	await _wait(2.5)
	await _shot("map", 2.0)
	main.close_map()
	get_window().size = Vector2i(1280, 720)
	await _wait(1.0)
	for kind in ["mill", "sawmill", "storage"]:
		if ids.has(kind):
			main.select_building(ids[kind])
			break
	await _wait(1.5)
	await _shot("hud_720", 2.0)
	main.deselect()
	print("MPVIEW SHOTS done: " + out_dir)
	get_tree().quit()

## Teleport player pid's hero (WORLD cheat acting on pid; pid 0 = today's single-player cheat).
func _tp(t: Vector2i, pid: int) -> void:
	main.sim.enqueue(Commands.cheat(main.sim.tick, "tp", [posmod(t.x, Defs.WORLD_W), t.y], pid))

## Shortest signed x distance on the wrapping world.
static func _wrap_dx(dx: int) -> int:
	var w := Defs.WORLD_W
	dx = posmod(dx, w)
	return dx - w if dx > w / 2 else dx

func _wait(s: float) -> void:
	await get_tree().create_timer(s).timeout

func _shot(name: String, zoom: float) -> void:
	if main.zoom != zoom:
		main._set_zoom(zoom)
		await _wait(1.2)                 # let chunks stream in at the new zoom
	await RenderingServer.frame_post_draw
	var img: Image = get_viewport().get_texture().get_image()
	var p := out_dir.path_join("mp_me%d_%s.png" % [me, name])
	img.save_png(p)
	print("MPVIEW SHOT " + p)
