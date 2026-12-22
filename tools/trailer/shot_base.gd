extends RefCounted
## Lane trailer: what every shot shares: boot the real game, land a world, a camera on rails, time of day, staging.
## All staging goes through the game's own doors (world store, landing, colony.place + debug_complete as the sandbox and
## the bench do, commands). The camera moves in whole screen pixels at whole-number zooms, so no pixel ever swims.

const Defs = preload("res://sim/defs.gd")
const Commands = preload("res://sim/commands.gd")
const Orders = preload("res://sim/orders.gd")
const Prewarm = preload("res://game/prewarm.gd")
const T = Defs.Terrain
const VIEW := Vector2(1920, 1080)
const FAR := Vector2(-4000, -4000)

## The game's free camera slot (main.command), steered by the shot instead of the player. The hero is drawn where it
## stands, exactly as in Command mode; no card, no input.
class RailCam extends "res://game/command_mode.gd":
	var on := true
	var at := Vector2.ZERO           # view centre, world px (unwrapped)
	func steering() -> bool:
		return on and not main.title.visible
	func is_active() -> bool:
		return false
	func enter() -> void:
		pass
	func leave(_instant := false) -> void:
		pass
	func centre_on(_px: Vector2) -> void:
		pass
	func escape() -> bool:
		return false
	func handle_key(_e: InputEventKey) -> bool:
		return false
	func handle_input(_e: InputEvent) -> bool:
		return false
	func camera_px(_hero: Vector2, _delta: float) -> Vector2:
		var z: float = main.zoom
		return Vector2(roundf(at.x * z) / z, roundf(at.y * z) / z)

var st                               # the SceneTree (tools/trailer/shoot.gd)
var args := {}
var main
var sim:
	get: return main.sim
var col:
	get: return main.sim.colony
var cam: RailCam
var frames := 120
var hold := true                 # the staged moment waits for the first frame (off for shots that open screens)
var worlds := "user://trailer_worlds/"

# --- a shot overrides these ---------------------------------------------------------------------------------------
func setup() -> void:
	pass

func frame(_i: int) -> void:
	pass

# --- boot / world -------------------------------------------------------------------------------------------------
func arg(k: String, d = "") -> String:
	return String(args.get(k, str(d)))

func note(s: String) -> void:
	print("SHOT %s %s" % [st.shot_name, s])

func wait(n: int) -> void:
	for i in n:
		await st.process_frame

func boot() -> void:
	RenderingServer.render_loop_enabled = false
	Prewarm.done = true
	main = load("res://main.tscn").instantiate()
	main.show_title = false
	main.save_dir = "user://trailer_saves/"
	main.worlds_dir = worlds
	st.root.add_child(main)
	await wait(2)
	main.chunks.async_gen = false
	main.hud_hidden = true
	main.mouse_override = FAR
	cam = RailCam.new()
	cam.main = main
	cam.name = "TrailerCam"
	cam.set_process(false)
	cam.set_process_input(false)
	main.add_child(cam)
	main.command = cam

## A new world, landed the way Create New World lands it. meta: world_type / sandbox_start / instant_build / dev_start.
func land(seed_n: int, meta_more := {}, difficulty: int = Defs.Difficulty.CHILL) -> void:
	var meta: Dictionary = main.world_store.create_world("Trailer", seed_n, difficulty, "")
	for k in meta_more:
		meta[k] = meta_more[k]
	main.world_store.save_meta(meta)
	var err: String = main._land_new_world(String(meta.id))
	main.title.visible = false
	main.hud_hidden = true
	if main.landing_laws != null and main.landing_laws.is_open():
		main.landing_laws.close()
	note("landed seed=%d err='%s' home=%s people=%d buildings=%d calm=%.2f" % [seed_n, err, col.home, col.agents.size(),
		col.buildings.size(), calm_air(col.home, 34)])

## Share of the ground round c in the temperate biome. The other biomes draw their weather (rain, dust, snow) all the
## time (game/art/ambient.gd), and v0.2.10 has no weather to show, so a shot stands where this is near 1.
func calm_air(c: Vector2i, r: int) -> float:
	var n := 0
	var ok := 0
	for y in range(-r / 2, r / 2 + 1, 6):
		for x in range(-r, r + 1, 6):
			n += 1
			if sim.world.biome(c.x + x, c.y + y) == 0:
				ok += 1
	return float(ok) / float(n)

## Frames for textures, chunk bakes and fades to land before the shot starts (drawn, then dropped by SHOT_SKIP).
## First of all the game's own landing cover ("Loading world...") must be gone: the biomes bake on worker threads.
func settle(n := 24) -> void:
	RenderingServer.render_loop_enabled = true
	await wait(2)
	var k := 0
	while k < 1500 and main.chunks.get_children().any(func(c): return c.name.begins_with("LandingCover")):
		OS.delay_msec(20)                        # the bake runs in real time, the film clock does not
		await wait(1)
		k += 1
	note("cover gone after %d frames" % k)
	await wait(n)

func run(ticks: int) -> void:
	for i in ticks:
		sim.step()
	sim.events.clear()

# --- camera -------------------------------------------------------------------------------------------------------
func look(tile: Vector2, zoom: float) -> void:
	if main.hud_hidden and main.selection != null:       # the work areas' dashed outlines are HUD too
		for v in main.selection.find_children("Area*", "", true, false):
			v.modulate.a = 0.0
	if main.zoom != zoom:
		main._set_zoom(zoom)
	cam.at = tile * Defs.TILE_PX

static func ease_io(t: float) -> float:
	t = clampf(t, 0.0, 1.0)
	return t * t * (3.0 - 2.0 * t)

# --- staging ------------------------------------------------------------------------------------------------------
func reveal(at: Vector2i, r: int) -> void:
	var me = sim.player(int(col.pid))
	if me != null and me.explore != null:
		me.explore.reveal_disc(sim.world, at.x, at.y, r)

func hero_to(t: Vector2) -> void:
	sim.hero_x = posmod(int(t.x * Defs.SUB), Defs.WORLD_W * Defs.SUB)
	sim.hero_y = int(t.y * Defs.SUB)
	sim.prev_x = sim.hero_x
	sim.prev_y = sim.hero_y
	main._reset_view()

## No storm in the picture (weather is not in what the trailer shows).
func calm_sky() -> void:
	sim.storm_t = 0
	sim.storm_next = sim.tick + 30 * 3600

func terrain(x: int, y: int) -> int:
	return sim.world.tile(posmod(x, Defs.WORLD_W), clampi(y, 0, Defs.WORLD_H - 1))

## Share of each terrain in a w x h tile box round `c`, sampled every `step` tiles. Array indexed by Defs.Terrain.
func mix(c: Vector2i, w: int, h: int, step := 3) -> PackedFloat32Array:
	var n := PackedFloat32Array()
	n.resize(Defs.TERRAIN_COUNT)
	var tot := 0
	for y in range(c.y - h / 2, c.y + h / 2, step):
		for x in range(c.x - w / 2, c.x + w / 2, step):
			n[terrain(x, y)] += 1.0
			tot += 1
	for i in n.size():
		n[i] /= maxi(tot, 1)
	return n

## The best places near `from` by score(mix) (higher is better), at least `apart` tiles from one another.
func scout(from: Vector2i, r: int, grid: int, box: Vector2i, score: Callable, want := 5, apart := 40) -> Array:
	var all: Array = []
	for y in range(from.y - r, from.y + r + 1, grid):
		if y < box.y or y > Defs.WORLD_H - box.y:
			continue
		for x in range(from.x - r, from.x + r + 1, grid):
			var c := Vector2i(x, y)
			var v: float = score.call(mix(c, box.x, box.y, 5), c)
			if v > 0.0:
				all.append([v, c])
	all.sort_custom(func(a, b): return a[0] > b[0])
	var out: Array = []
	for e in all:
		if out.all(func(o): return Vector2(o[1] - e[1]).length() >= apart):
			out.append(e)
			if out.size() >= want:
				break
	return out

## An open work area through the game's own command: whoever has nothing else to do goes and works there.
func work_area(kind: String, a: Vector2i, b: Vector2i) -> void:
	sim.enqueue(Orders.cmd_area(sim.tick, kind, posmod(a.x, Defs.WORLD_W), a.y, posmod(b.x, Defs.WORLD_W), b.y))

## The corner cards that explain the game to a new player ("Controls", "Your first steps", goals), out of the picture.
func no_cards() -> void:
	if main.hud_survival != null:
		main.hud_survival.close_help()
	sim.players[0].goals.dismissed = true
	_fade_cards(main)

func _fade_cards(n: Node) -> void:
	for q in n.get_children():
		var sc = q.get_script()
		if q is CanvasLayer and sc != null and String(sc.resource_path).ends_with("ui/goal_cards.gd"):
			q.visible = false
		_fade_cards(q)

## The game's own console command for a sandbox world (unlock_tech, give).
func cheat(name: String, a: Array) -> void:
	var c := Commands.cheat(sim.tick, name, a)
	c["by"] = -1
	sim.enqueue_net(c)

## Which age the town's roofs show: 0 thatch and timber, 1 tile and slate, 2 modern. Setup only: the sandbox starts with
## everything researched; an earlier town simply has not researched the last things yet.
func set_era(e: int) -> void:
	var t = col.tech
	if e < 2:
		for id in t.ERA_2_NODES:
			t.done.erase(id)
	if e < 1:
		for id in t.ERA_1_NODES:
			t.done.erase(id)
	note("era %d" % t.era())

## Wild ground: clumps of wood, bushes and a few rocks on the open grass of `r`, except where `free` says no.
func wild(r: Rect2i, dense: float, free: Callable) -> void:
	var nz := FastNoiseLite.new()
	nz.seed = 9
	nz.frequency = 0.21
	for y in range(r.position.y, r.end.y):
		for x in range(r.position.x, r.end.x):
			if terrain(x, y) != T.GRASS or free.call(x, y):
				continue
			var v := nz.get_noise_2d(x, y)
			var h := posmod(x * 73 + y * 151, 97)
			var k := -1
			if v > 0.42 - dense:
				k = T.BUSH if h % 5 == 0 else T.FOREST
			elif h < 2:
				k = T.ROCK
			elif h < 4:
				k = T.BUSH
			if k >= 0:
				sim.world.set_tile(posmod(x, Defs.WORLD_W), y, k)

## No grazing animals in a battle.
func no_herd(c: Vector2, r: float) -> void:
	for a in sim.creatures.list.duplicate():
		if Vector2(float(a.x) / Defs.SUB - c.x, float(a.y) / Defs.SUB - c.y).length() < r:
			sim.creatures.list.erase(a)

## The words of the trailer lie at one fixed place on the screen (captions.gd BASE): no tree, bush or rock stands
## behind them. `at` = the tile in the middle of the picture, `half` = half the width of the words in screen pixels.
func plain_ground(at: Vector2, zoom: float, half := 330.0) -> void:
	var px := Defs.TILE_PX * zoom
	var a := Vector2i((at + Vector2(-half, 240.0) / px).floor())
	var b := Vector2i((at + Vector2(half, 310.0) / px).ceil()) + Vector2i(1, 3)       # a tree is taller than its tile
	field(Rect2i(a, b - a), 0.0)

const GROWN := [T.FOREST, T.BUSH, T.BUSH_PICKED, T.BOULDER, T.STUMP, T.ROCK]

## Setup: thin the wood on a field, leaving a few clumps standing.
func field(r: Rect2i, leave := 0.1) -> void:
	var nz := FastNoiseLite.new()
	nz.seed = 5
	nz.frequency = 0.16
	for y in range(r.position.y, r.end.y):
		for x in range(r.position.x, r.end.x):
			if terrain(x, y) in GROWN and (leave <= 0.0 or nz.get_noise_2d(x, y) < 0.42 - leave):
				sim.world.set_tile(posmod(x, Defs.WORLD_W), y, T.GRASS)
