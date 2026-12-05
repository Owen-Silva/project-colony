extends Node
## --bench[=seconds]: a scripted colony on the east-west seam (storage, woodcutter, quarry,
## forager, sawmill, all staffed, 12 colonists) running at 3x. The hero watches it for the
## first half, then walks the old streaming route (east, zoomed out) while the colony keeps
## running. Prints one BENCH line (FPS, 1%-low, worst frame, worst/avg sim tick, production)
## and quits. --shot also saves a screenshot of the colony and one zoomed out (causes a hitch:
## don't use --shot for the numbers). Setup goes through commands like a player; only the
## construction is finished instantly (debug_complete) so the chain runs from the start.

const Defs = preload("res://sim/defs.gd")
const Commands = preload("res://sim/commands.gd")
const T = Defs.Terrain

var main
var seconds := 40.0
var shot := false
var _t := 0.0
var _deltas := PackedFloat32Array()
var _shot_done := false
var _zoom_shot_done := false
var _start_laps := 0
var _crossed := false
var _ids := {}

const WARMUP := 2.0
const COLONISTS := 12

## (fraction of the run, move dir, zoom)
const ROUTE := [
	[0.00, Vector2i(0, 0), 3],
	[0.25, Vector2i(0, 0), 2],      # colony in view, zoomed out a step
	[0.55, Vector2i(1, 0), 2],      # walk east (3x speed), colony keeps running off-screen
	[0.70, Vector2i(1, -1), 1],     # zoomed all the way out: most chunks on screen
	[0.85, Vector2i(-1, 1), 1],
	[1.00, Vector2i(0, 0), 1],
]

func _ready() -> void:
	_start_laps = main.laps
	var sim = main.sim
	var c = sim.colony
	var h: Vector2i = c.home
	var plan := [
		["storage", h],
		["sawmill", h],
		["woodcutter", _nearest(sim, [T.FOREST], h)],
		["quarry", _nearest(sim, [T.ROCK, T.BOULDER], h)],
		["forager", _nearest(sim, [T.BUSH], h)],
	]
	for e in plan:
		var p := _spot(sim, e[0], e[1])
		if p.x < 0:
			print("BENCH warning: no spot for ", e[0])
			continue
		var id: int = c.next_id
		sim.enqueue(Commands.place(sim.tick, e[0], p.x, p.y))
		sim.step()
		if c.building(id) != null:
			c.debug_complete(id)
			_ids[e[0]] = id
	c.add_colonists(COLONISTS - c.population())
	for k in _ids:
		sim.enqueue(Commands.set_workers(sim.tick, _ids[k], 2))
	sim.enqueue(Commands.set_speed(sim.tick, 3))
	print("BENCH start: %.0f s, renderer %s, colony %s at home %s" % [seconds, main.renderer_name(), _ids.keys(), h])

## Nearest tile of any of these terrains within 40 tiles (else `from`).
func _nearest(sim, types: Array, from: Vector2i) -> Vector2i:
	for r in 40:
		for oy in range(-r, r + 1):
			for ox in range(-r, r + 1):
				if maxi(absi(ox), absi(oy)) == r and types.has(sim.world.tile(from.x + ox, from.y + oy)):
					return Vector2i(posmod(from.x + ox, Defs.WORLD_W), from.y + oy)
	return from

## A valid spot near `near` with a free walkway ring around the footprint.
func _spot(sim, kind: String, near: Vector2i) -> Vector2i:
	var sz: Vector2i = Defs.BUILDINGS[kind].size
	for r in range(2, 30):
		for oy in range(-r, r + 1):
			for ox in range(-r, r + 1):
				if maxi(absi(ox), absi(oy)) != r:
					continue
				var x := posmod(near.x + ox, Defs.WORLD_W)
				var y := near.y + oy
				if sim.placement_error(kind, x, y) != "":
					continue
				var ok := true
				for ry in range(-1, sz.y + 1):
					for rx in range(-1, sz.x + 1):
						if sim.world.blocked.has(Defs.tkey(x + rx, y + ry)) or not sim.world.passable(x + rx, y + ry):
							ok = false
				if ok:
					return Vector2i(x, y)
	return Vector2i(-1, -1)

func _process(delta: float) -> void:
	_t += delta
	if _t > WARMUP:
		_deltas.append(delta)
	var f := _t / seconds
	for step in ROUTE:
		if f >= step[0]:
			main.move_override = _unstick(step[1], delta)
			if main.zoom != step[2]:
				main._set_zoom(step[2])
	if main.laps != _start_laps:
		_crossed = true
	if shot and not _shot_done and f >= 0.38 and main.selected_id == 0 and _ids.has("sawmill"):
		main.select_building(_ids["sawmill"])     # show the building panel in the colony shot
	if shot and not _shot_done and f >= 0.4:
		_shot_done = true
		var p := "user://bench_colony.png"
		get_viewport().get_texture().get_image().save_png(p)
		print("BENCH screenshot: " + ProjectSettings.globalize_path(p))
	if shot and _shot_done and main.selected_id != 0 and f >= 0.45:
		main.deselect()
	if shot and not _zoom_shot_done and f >= 0.8:
		_zoom_shot_done = true
		var p2 := "user://bench_zoom1.png"
		get_viewport().get_texture().get_image().save_png(p2)
		print("BENCH screenshot: " + ProjectSettings.globalize_path(p2))
	if _t >= seconds:
		_finish()

## If the hero is stuck against a building/water/mountain, turn (8 headings) so the walk
## keeps streaming new chunks instead of standing still.
var _turn := 0
var _stuck_t := 0.0
var _last_px := Vector2.ZERO
func _unstick(dir: Vector2i, delta: float) -> Vector2i:
	if dir == Vector2i.ZERO:
		return dir
	var dirs := [Vector2i(1, 0), Vector2i(1, 1), Vector2i(0, 1), Vector2i(-1, 1), Vector2i(-1, 0), Vector2i(-1, -1), Vector2i(0, -1), Vector2i(1, -1)]
	if main.render_px.distance_to(_last_px) < 0.5:
		_stuck_t += delta
		if _stuck_t > 0.3:
			_stuck_t = 0.0
			_turn += 1
	else:
		_stuck_t = 0.0
	_last_px = main.render_px
	return dirs[(dirs.find(dir) + _turn) % 8]

func _finish() -> void:
	set_process(false)
	var n := _deltas.size()
	var total := 0.0
	for d in _deltas:
		total += d
	var sorted := _deltas.duplicate()
	sorted.sort()
	var k := maxi(1, n / 100)
	var worst_sum := 0.0
	for i in range(n - k, n):
		worst_sum += sorted[i]
	var t: Vector2i = main.sim.hero_tile()
	var c = main.sim.colony
	var clk = main.clock
	print("BENCH result: renderer=%s avg_fps=%.1f low1_fps=%.1f worst_frame_ms=%.2f worst_tick_ms=%.2f avg_tick_ms=%.3f ticks=%d worst_chunk_gen_ms=%.2f worst_chunk_build_ms=%.2f chunks_built=%d frames=%d seam_crossed=%s hero_tile=%d,%d" % [
		main.renderer_name(), n / total, k / worst_sum, sorted[n - 1] * 1000.0,
		clk.worst_step_usec / 1000.0, clk.step_usec_total / 1000.0 / maxi(1, clk.steps_total), clk.steps_total,
		main.chunks.worst_gen_ms, main.chunks.worst_build_ms, main.chunks.built_total, n,
		str(_crossed), t.x, t.y])
	print("BENCH colony: colonists=%d buildings=%d produced logs=%d stone=%d food=%d planks=%d stock=%s hunger=%d diffs=%d" % [
		c.population(), c.buildings.size(), c.produced[0], c.produced[1], c.produced[2], c.produced[3],
		str(c.stock), c.hunger, main.sim.world.diff_count()])
	get_tree().quit()
