extends Node
## QA: what is in the longest picture after a landing? Looks at every picture between start(tick) and stop(what) and says of the
## long ones (LANDP lines): how long the engine drew, what the game's own parts took, how many squares of ground came, how
## much texture and mesh memory was added, which kinds of item were on the screen for the first time ever, which were drawn
## anew, which side pictures (SubViewport) were made, and which cache files appeared or grew (Mesa needs
## MESA_SHADER_CACHE_DIR and MESA_DISK_CACHE_MULTI_FILE=true; another thread writes them, up to a few pictures later).
## A kind of item = script, class, shader, texture filter, the window it is in.
## LAND_SPLIT=1: a new kind of item is held back, the picture is drawn without it, then with it, twice: the first time less
## the second is what its first use costs.
## Attach it early: what was on the screen before start() is known by then.

const Bake = preload("res://game/art/biome_bake.gd")
const DrawProbe = preload("res://tools/qa/draw_probe.gd")
const LandCache = preload("res://tools/qa/land_cache.gd")
const PARTS := ["view", "sim", "chunks", "layers", "sprites", "night", "hud"]
const INFO := {"texture": RenderingServer.RENDERING_INFO_TEXTURE_MEM_USED, "mesh": RenderingServer.RENDERING_INFO_BUFFER_MEM_USED}
const LONG_MS := 60.0                 # so much over the middle picture = a long one

var main
var split := false
var on := false
var rows: Array = []
var _names := DrawProbe.new()         # its words for a script and a shader
var _known := {}                      # instance id of an item -> [material, filter, kind]
var _seen := {}                       # kind -> true: was on the screen once
var _redrawn := {}                    # instance id -> true: its _draw ran for this picture
var _again := {}                      # kind -> true: was drawn anew once
var _row := {}
var _was := {}                        # the numbers of the picture before
var _t := 0
var _draw := 0
var _mine := false                    # my own pictures (split) are not the game's
var _n := 0
var _cache := LandCache.new()
var _before := {}
var _landing := -1
var _down_ms := -1
var _mask := ""
var _vps := {}

static func attach(p_main) -> Node:
	var n = load("res://tools/qa/land_probe.gd").new()
	n.main = p_main
	n.split = OS.get_environment("LAND_SPLIT") == "1"
	p_main.get_tree().root.add_child(n)
	return n

func _init() -> void:
	process_priority = (1 << 30) + 2
	process_mode = Node.PROCESS_MODE_ALWAYS

func _ready() -> void:
	RenderingServer.viewport_set_measure_render_time(get_tree().root.get_viewport_rid(), true)
	RenderingServer.frame_pre_draw.connect(func(): _t = Time.get_ticks_usec())
	RenderingServer.frame_post_draw.connect(func(): _draw += 0 if _mine else Time.get_ticks_usec() - _t)
	get_tree().process_frame.connect(_frame)

func _exit_tree() -> void:
	_names.free()

func start(landing: int) -> void:
	rows.clear()
	_row = {}
	_landing = landing
	_down_ms = -1
	_mask = ""
	_before = _cache.scan()
	_was = _numbers()
	on = true

## Keep both views still for the whole window, even if one game is running slowly.
func finish_window() -> void:
	var until := Time.get_ticks_msec() + 30000
	while _down_ms < 0 or Time.get_ticks_msec() - _down_ms < 12000 or main.uni.tick < _landing + 360:
		if Time.get_ticks_msec() >= until:
			print("LANDP window incomplete at tick ", main.uni.tick)
			break
		await get_tree().process_frame
	for i in 6:                       # late writes
		await get_tree().process_frame
	stop("first landing")
	set_process(false)

# ---------------------------------------------------------------- one picture

func _process(_d: float) -> void:
	_n += 1
	if on or _n % 6 == 0:                # after everything that is put off to the end of this frame: the items are drawn by then
		(func(): (func(): _look.call_deferred()).call_deferred()).call_deferred()

func _numbers() -> Dictionary:
	var d := {"built": int(main.chunks.built_total)}
	for k in INFO:
		d[k] = RenderingServer.get_rendering_info(INFO[k])
	for k in PARTS:
		d["ms " + k] = int(main.prof.get(k, 0))
	return d

func _frame() -> void:
	if not on:
		_draw = 0
		return
	var now := _numbers()
	if not _row.is_empty():
		_row.draw = _draw / 1000.0
		_row.cache = _cache.changes()
		_row.files = _row.cache.size()
		for k: String in now:
			_row[k] = int(now[k]) - int(_was[k])
		_row.cpu = RenderingServer.viewport_get_measured_render_time_cpu(get_tree().root.get_viewport_rid())
		rows.append(_row)
	_was = now
	_row = {}
	_draw = 0

func _look() -> void:
	var t := Time.get_ticks_usec()
	var fresh := {}                      # kind -> its items, for the first time on the screen
	var anew := {}                       # kind -> how many were drawn anew
	var items := {}                      # kind -> the items drawn anew, a kind that was not drawn anew before
	var vps := {}
	_walk(get_tree().root, 0, null, "", fresh, anew, items, vps)
	_redrawn.clear()
	for k in fresh:
		_seen[k] = true
	for k in items:
		_again[k] = true
	if on:
		var ms := Time.get_ticks_msec()
		if _down_ms < 0 and main.uni.tick >= _landing:
			_down_ms = ms
		var tex: Texture2D = main.night.mat.get_shader_parameter("key_mask")
		var mask := "default" if tex == null else "%dx%d" % [tex.get_width(), tex.get_height()]
		var tile := "%s squares, %d waiting" % [main.chunks._live.size(), main.chunks.objects.pending() if main.chunks.objects != null else 0]
		_row = {"tick": int(main.uni.tick), "planet": int(main.space_ui.here()), "fresh": fresh.keys().map(func(k): return "%s x%d" % [k, fresh[k].size()]),
			"ms": ms, "frame": Engine.get_frames_drawn(), "day": main.sim.day_time, "mask": mask, "changed": mask != _mask,
			"keyed": main.night.mat.get_shader_parameter("keyed_on"),
			"anew": anew, "ground": tile, "vps": vps.keys().filter(func(k): return not _vps.has(k)), "split": "", "stale": main.chunks._stale.size()}
		_mask = mask
		if split and not (fresh.is_empty() and items.is_empty()):
			for k in items:
				if not fresh.has(k):
					fresh[k] = items[k]
			_row.split = _split(fresh)
		_row.look = (Time.get_ticks_usec() - t) / 1000.0
	_vps = vps

func _walk(n: Node, filt: int, mat, where: String, fresh: Dictionary, anew: Dictionary, items: Dictionary, vps: Dictionary) -> void:
	if n is CanvasItem:
		if not n.visible:
			return
		if n.texture_filter != CanvasItem.TEXTURE_FILTER_PARENT_NODE:
			filt = n.texture_filter
		if not n.use_parent_material:
			mat = n.material
		var id := n.get_instance_id()
		var e = _known.get(id)
		var first: bool = e == null
		if first:
			n.draw.connect(func(): _redrawn[id] = true)
		if first or e[0] != mat or e[1] != filt or e[3] != where:
			e = [mat, filt, "%s, %s, %s, filter %d%s" % [_names._script_of(n), n.get_class(), _shader(n, mat), filt, where], where]
			_known[id] = e
		var kind: String = e[2]
		if (not _seen.has(kind) or fresh.has(kind)) and _on_screen(n):
			if not fresh.has(kind):
				fresh[kind] = []
			fresh[kind].append(n)
		if _redrawn.has(id) or first:
			anew[kind] = int(anew.get(kind, 0)) + 1
			if (not _again.has(kind) or items.has(kind)) and _on_screen(n):
				if not items.has(kind):
					items[kind] = []
				items[kind].append(n)
	elif (n is CanvasLayer or n is Window) and not n.visible:
		return
	elif n is SubViewport:
		where = ", in the side picture %s %s" % [_names._script_of(n), n.size]
		if n.render_target_update_mode != SubViewport.UPDATE_DISABLED:
			vps["%s %s mode %d #%d" % [_names._script_of(n), n.size, n.render_target_update_mode, n.get_instance_id() % 100000]] = true
	for c in n.get_children(true):
		_walk(c, filt, mat, where, fresh, anew, items, vps)

func _shader(n: CanvasItem, mat) -> String:
	if mat is CanvasItemMaterial:
		return "blend %d light %d" % [mat.blend_mode, mat.light_mode]
	var s: String = _names._shader_of(n)
	return "shader " + s if s != "" else "shader #%x" % (mat.shader.code.hash() & 0xffffff)

func _on_screen(n: CanvasItem) -> bool:
	var r := RenderingServer.debug_canvas_item_get_rect(n.get_canvas_item())
	return r.has_area() and (n.get_global_transform_with_canvas() * r).intersects(n.get_viewport().get_visible_rect())

# ---------------------------------------------------------------- the same picture, one kind after the other

func _time() -> float:
	var t := Time.get_ticks_usec()
	RenderingServer.force_draw(false)
	return (Time.get_ticks_usec() - t) / 1000.0

func _split(kinds: Dictionary) -> String:
	_mine = true
	var hidden := {}
	for k in kinds:
		for n: CanvasItem in kinds[k]:
			hidden[n.get_canvas_item()] = true
			RenderingServer.canvas_item_set_visible(n.get_canvas_item(), false)
	var base := [_time(), _time()]
	var text := "without them %.0f then %.0f ms" % base
	var sum := 0.0
	for k in kinds:
		for n: CanvasItem in kinds[k]:
			var p: Node = n
			while p != null:                 # an item is only drawn when those above it are
				if p is CanvasItem and hidden.erase(p.get_canvas_item()):
					RenderingServer.canvas_item_set_visible(p.get_canvas_item(), true)
				p = p.get_parent()
		var one := _time()
		var two := _time()
		sum += one - two
		if one - two > 6.0:
			text += "; %.0f then %.0f ms with %s x%d" % [one, two, k, kinds[k].size()]
	_mine = false
	return text + "; first use of all %d kinds %.0f ms" % [kinds.size(), sum]

# ---------------------------------------------------------------- what it was

## Prints it and gives back {"mid", "top", "n"}: the middle and the longest drawing, and how many were long.
func stop(what: String) -> Dictionary:
	on = false
	if rows.is_empty():
		print("LANDP %s: no pictures" % what)
		return {"n": 0, "mid": 0.0, "top": 0.0}
	var all: Array = rows.map(func(r): return r.draw)
	all.sort()
	var mid: float = all[all.size() / 2]
	var shown := -1
	for i in range(1, rows.size()):
		if rows[i].planet != rows[i - 1].planet and rows[i].planet >= 0:
			shown = rows[i].tick
	var looks: Array = rows.map(func(r): return r.look)
	looks.sort()
	print("LANDP %s: %d pictures, drawing: middle %.1f ms, longest %.1f ms; %d programs written; my own look %.1f ms a picture; planet shown at tick %d" % [what, rows.size(), mid,
		all[-1], rows.reduce(func(a, r): return a + r.files, 0), looks[looks.size() / 2], shown])
	print("LANDP touchdown tick=%d" % _landing)
	for path in _before:
		print("LANDP BEFORE %s %d" % [path, _before[path]])
	var long := 0
	for i in rows.size():
		var r: Dictionary = rows[i]
		var is_long: bool = r.draw > mid + LONG_MS
		var stamp := "frame=%d tick=%d wall=%+.3fs planet=%d day=%d keyed=%s mask=%s" % [r.frame, r.tick, (r.ms - _down_ms) / 1000.0, r.planet, r.day, r.keyed, r.mask]
		if r.changed:
			print("LANDP MASK %s draw=%.1fms" % [stamp, r.draw])
		var parted: bool = r.split != "" and r.split.contains(" ms with ")
		if not is_long and r.fresh.is_empty() and r.files == 0 and not parted:
			continue
		long += int(is_long)
		var later := []
		for j in range(i, mini(rows.size(), i + 6)):
			later.append(rows[j].files)
		print("LANDP %s %s: %+.1f s, tick %d, draw %.0f ms (window %.0f ms), look %.0f ms; %s; ground: %d built, %s, %d stale; memory: texture %+d KB, mesh %+d KB; programs written now and after: %s" % [
			"LONG" if is_long else "new", what, (r.tick - _landing) / 30.0, r.tick, r.draw, rows[mini(rows.size() - 1, i + 1)].cpu, r.look,
			", ".join(PARTS.map(func(k): return "%s %.1f" % [k, r["ms " + k] / 1000.0])), r.built, r.ground, r.stale, r.texture / 1024, r.mesh / 1024, later])
		if is_long and r.cache.is_empty():
			print("LANDP CACHE none ", stamp)
		for e: Array in r.cache:
			print("LANDP CACHE %s %s %d -> %d %s" % ["new" if e[3] else "grew", e[0], e[1], e[2], stamp])
		if not r.vps.is_empty():
			print("LANDP   side pictures: ", " | ".join(r.vps))
		for k in r.fresh:
			print("LANDP   first time on the screen: ", k)
		if is_long:
			var a: Array = r.anew.keys().map(func(k): return "%s x%d" % [k, r.anew[k]])
			print("LANDP   drawn anew: ", " | ".join(a.slice(0, 25)))
		if r.split != "":
			print("LANDP   split: ", r.split)
	return {"n": long, "mid": mid, "top": all[-1]}
