extends RefCounted
## The time of every frame of the running game, and which part of the longest frame took it. For QA scripts:
##   start() ... stop(what) -> {"line", "n", "mid", "p99", "top"}; a picture between pause() and pause(5) is left out.
## The parts are main.prof (what main._process measures itself); a turn to another planet also has main._att_steps.
## "draw" = the engine draws the picture (first use of a shader or a texture is in it), "rest" = everything else, split in
## net (net/session.gd's own tick), scripts (every other _process), late (deferred calls up to the drawing) and after (from
## the drawing to the next frame: input, physics, the machine). A frame in which the flight's sky opens or goes says so.
## With FLY_COUNT=1 in the environment stop() also gives "count": what was drawn per frame, numbers a slow machine can't
## change (objects, draw calls, primitives; the canvas of the window alone; how often each script's _draw ran).

const Bake = preload("res://game/art/biome_bake.gd")
const PARTS := ["view", "sim", "chunks", "layers", "sprites", "night", "hud"]

var tree: SceneTree
var main
var rows: Array = []                  # [ms, tick, planet, parts text]
var on := false
var _last := 0
var _skip := 0
var _prof := {}
var _turn := 0
var _draw_t := 0
var _draw := 0                        # usec in drawing since the last frame
var _end: Node = null                 # runs after every other _process
var _end_t := 0
var _first := 0                       # when the drawing began, and when it was over
var _over := 0
var _net := 0
var _sky := false
var counting := OS.get_environment("FLY_COUNT") == "1"
var _counts: Array = []               # per recorded frame, see _info
var _now: Array = []                  # the frame just drawn
var _drew := {}                       # who -> times its _draw ran since the last frame
var _drawn := {}                      # the same, over all recorded frames
var _watching := false

class LastNode extends Node:
	var rec
	func _process(_d: float) -> void:
		rec._end_t = Time.get_ticks_usec()

func _net_us() -> int:
	return int(main.net.tick_us) if main.net != null else 0

func _init(t: SceneTree, m) -> void:
	tree = t
	main = m

## Every node that draws tells it (signal draw), whatever time it was made.
func _watch(n: Node) -> void:
	_watch_one(n)
	for c in n.get_children(true):
		_watch(c)

func _watch_one(n: Node) -> void:
	if n is CanvasItem and not n.has_meta(&"rec_seen"):
		n.set_meta(&"rec_seen", true)
		var sc = n.get_script()
		var who: String = n.get_class() if sc == null else sc.resource_path.get_file()
		n.draw.connect(_drew_one.bind(who if who != "" else "inner " + n.get_class()))

func _drew_one(who: String) -> void:
	_drew[who] = int(_drew.get(who, 0)) + 1

func _info() -> Array:
	var vp: RID = tree.root.get_viewport_rid()
	var canvas := RenderingServer.VIEWPORT_RENDER_INFO_TYPE_CANVAS
	return [RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_OBJECTS_IN_FRAME),
		RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME),
		RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_PRIMITIVES_IN_FRAME),
		RenderingServer.viewport_get_render_info(vp, canvas, RenderingServer.VIEWPORT_RENDER_INFO_OBJECTS_IN_FRAME),
		RenderingServer.viewport_get_render_info(vp, canvas, RenderingServer.VIEWPORT_RENDER_INFO_DRAW_CALLS_IN_FRAME),
		RenderingServer.viewport_get_render_info(vp, canvas, RenderingServer.VIEWPORT_RENDER_INFO_PRIMITIVES_IN_FRAME)]

## Middle of each number of _info, and _draw calls per frame of each script.
func _count() -> Dictionary:
	var mids: Array = []
	for i in 6:
		var one: Array = _counts.map(func(c): return int(c[i]))
		one.sort()
		mids.append(one[one.size() / 2] if not one.is_empty() else 0)
	var per := {}
	for who: String in _drawn:
		per[who] = snappedf(float(_drawn[who]) / maxi(1, _counts.size()), 0.001)
	return {"info": mids, "draws": per}

func start() -> void:
	rows.clear()
	_counts.clear()
	_drawn.clear()
	_drew.clear()
	if counting and not _watching:
		_watching = true
		_watch(tree.root)
		tree.node_added.connect(_watch_one)
	_last = 0
	_skip = 0
	if not on:
		tree.process_frame.connect(_frame)
		RenderingServer.frame_pre_draw.connect(_pre)
		RenderingServer.frame_post_draw.connect(_post)
		_end = LastNode.new()
		_end.rec = self
		_end.process_priority = 1 << 30
		_end.process_mode = Node.PROCESS_MODE_ALWAYS
		tree.root.add_child(_end)
	on = true

func _pre() -> void:
	_draw_t = Time.get_ticks_usec()
	if _first == 0:
		_first = _draw_t

func _post() -> void:
	_over = Time.get_ticks_usec()
	_draw += _over - _draw_t
	if counting:
		_now = _info()

func pause(frames := 100000) -> void:
	_skip = frames

func _frame() -> void:
	var now := Time.get_ticks_usec()
	var prof: Dictionary = main.prof.duplicate()
	if _skip > 0:
		_skip -= 1
		_last = 0
	elif _last > 0:
		var ms := (now - _last) / 1000.0
		var text := ""
		if ms > 40.0:                    # only a long frame needs its parts
			var rest := ms
			for k: String in PARTS:
				var part: float = (int(prof.get(k, 0)) - int(_prof.get(k, 0))) / 1000.0
				rest -= part
				text += "%s %.0f, " % [k, part]
			text += "draw %.0f, rest %.0f" % [_draw / 1000.0, rest - _draw / 1000.0]
			if rest - _draw / 1000.0 > 20.0 and _first > 0:
				var net := (_net_us() - _net) / 1000.0
				var late := (_first - _end_t) / 1000.0
				var after := (now - _over) / 1000.0
				text += " (net %.0f, scripts %.0f, late %.0f, after %.0f)" % [net, rest - _draw / 1000.0 - net - late - after, late, after]
			if _sky != main.space_ui.flight.is_open():
				text += ", the sky %s" % ("goes" if _sky else "opens")
			if main.uni._readers.values().any(func(rd): return not rd.done()):
				text += ", a worker makes a planet"
			if int(main._att_us) != _turn:
				text += ", turn (%s), paint %s, swap %.0f" % [", ".join(PackedStringArray(main._att_steps)),
					Bake.current().ms if Bake.current() != null else {}, main.chunks.landing_swap_ms]
		rows.append([ms, int(main.uni.tick), int(main.space_ui.here()), text])
		if counting and not _now.is_empty():
			_counts.append(_now)
			for who: String in _drew:
				_drawn[who] = int(_drawn.get(who, 0)) + int(_drew[who])
	_drew.clear()
	_last = now if _skip == 0 else 0
	_prof = prof
	_draw = 0
	_first = 0
	_net = _net_us()
	_sky = main.space_ui.flight.is_open()
	_turn = int(main._att_us)

func stop(what: String) -> Dictionary:
	if on:
		tree.process_frame.disconnect(_frame)
		RenderingServer.frame_pre_draw.disconnect(_pre)
		RenderingServer.frame_post_draw.disconnect(_post)
		_end.queue_free()
	on = false
	if rows.is_empty():
		return {"line": "frames of the %s: none" % what, "n": 0, "mid": 0.0, "p99": 0.0, "top": 0.0}
	var all: Array = rows.map(func(r): return r[0])
	all.sort()
	var by := rows.duplicate()
	by.sort_custom(func(a, b): return a[0] > b[0])
	var n := all.size()
	var out := {"n": n, "mid": all[n / 2], "p99": all[mini(n - 1, n * 99 / 100)], "top": all[-1]}
	if counting:
		out["count"] = _count()
	out["line"] = "frames of the %s: %d, middle %.1f ms, p99 %.1f ms, longest %.1f ms; the longest: %s" % [what, n, out.mid, out.p99, out.top,
		" | ".join(by.slice(0, 4).map(func(r): return "%.0f ms (tick %d, planet %d: %s)" % r))]
	return out
