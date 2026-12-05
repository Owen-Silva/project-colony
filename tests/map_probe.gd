extends SceneTree
## Map render probe: starts a game (no title), opens the map view, lets it build, then grabs the
## real rendered frame and measures the map area. Needs a real renderer (windowed or xvfb); run by
## tests/test_map.gd as a child process, or by hand:
##   <godot> --path . -s tests/map_probe.gd [-- --out=C:/path/shot.png --minimap]
## Prints two lines, `MAPPROBE minimap ...` (map closed) then `MAPPROBE map ok=<0|1> var=<luma variance> colors=<distinct terrain colours seen>
## terrain_px=<pixels matching a terrain colour> icons=<building colour px> hero=<hero colour px> ...`
## and exits 0 (measurement only; the caller judges).

const MapView = preload("res://game/map_view.gd")
const Minimap = preload("res://game/minimap.gd")

var m
var _frame := 0
var _t := 0.0
var _opened_at := -1.0
var _out := ""
var _done := false
var mini
var _last_built := -1
var _stable_since := 0.0

func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			_out = a.substr(6)
	m = load("res://game/main.gd").new()
	m.show_title = false
	m.save_dir = "user://probe_saves/"
	root.add_child(m)
	m.quick_path = "user://probe_quick.json"

## The root enters the tree after _initialize(), so main._ready() (sim, map view) runs later:
## add the minimap on the first frame.
func _add_minimap() -> void:
	var layer := CanvasLayer.new()
	layer.layer = 4
	m.add_child(layer)
	mini = Minimap.new()
	layer.add_child(mini)
	mini.setup(m.sim, m.map_view)

func _process(delta: float) -> bool:
	if _done:
		return true
	_frame += 1
	_t += delta
	if mini == null:
		_add_minimap()
	if _opened_at < 0.0 and _t > 0.8 and _frame > 10:
		_measure_minimap()
		m.open_map()
		_opened_at = _t
		return false
	if _opened_at >= 0.0:
		var mv = m.map_view
		if mv.chunks_built != _last_built:
			_last_built = mv.chunks_built
			_stable_since = _t
		var settled: bool = mv.chunks_built > 0 and _t - _stable_since > 0.4
		if (settled and _t - _opened_at > 0.6) or _t - _opened_at > 6.0:
			_measure()
			_done = true
	if _t > 20.0:
		print("MAPPROBE map ok=0 reason=timeout")
		_done = true
	return false

func _grab() -> Image:
	var img: Image = root.get_texture().get_image()
	if img == null or img.is_empty():
		return null
	img.convert(Image.FORMAT_RGB8)
	return img

func _measure_minimap() -> void:
	var img := _grab()
	if img == null:
		print("MAPPROBE minimap ok=0 reason=no_image")
		return
	if _out != "":
		img.save_png(_out.get_basename() + "_minimap.png")
	var r := Rect2i(mini.get_global_rect().grow(-3))
	var st := measure(img, r, MapView.MAP_COLORS, 1)
	print("MAPPROBE minimap ok=1 var=%.1f colors=%d terrain_px=%d icons=%d hero=%d rect=%s" % [
		st.var, st.colors, st.terrain_px, st.icons, st.hero, r])

func _measure() -> void:
	var mv = m.map_view
	var img := _grab()
	if img == null:
		print("MAPPROBE map ok=0 reason=no_image renderer=%s" % RenderingServer.get_current_rendering_driver_name())
		return
	if _out != "":
		img.save_png(_out)
	var stats := measure(img, Rect2i(240, 180, 800, 460), MapView.MAP_COLORS, 2)
	print("MAPPROBE map ok=1 var=%.1f colors=%d terrain_px=%d icons=%d hero=%d size=%s chunks=%d renderer=%s img=%dx%d" % [
		stats.var, stats.colors, stats.terrain_px, stats.icons, stats.hero, mv.size, mv.chunks_built,
		RenderingServer.get_current_rendering_driver_name(), img.get_width(), img.get_height()])

## Luma variance over `r` (sampled every `step` px), how many of the palette colours appear (>= 20 px
## each, +-3 per channel), terrain pixels, building-kind pixels, hero-orange pixels.
static func measure(img: Image, r: Rect2i, palette: Array, step: int) -> Dictionary:
	var n := 0
	var s := 0.0
	var s2 := 0.0
	var hits := {}
	var terrain := 0
	var icons := 0
	var hero := 0
	var kinds: Array = MapView.KIND_COLORS.values()
	var hero_c := Color(1.0, 0.55, 0.15)
	r = r.intersection(Rect2i(Vector2i.ZERO, img.get_size()))
	for y in range(r.position.y, r.end.y, step):
		for x in range(r.position.x, r.end.x, step):
			var c := img.get_pixel(x, y)
			var l := c.r * 0.299 + c.g * 0.587 + c.b * 0.114
			s += l
			s2 += l * l
			n += 1
			for i in palette.size():
				if _near(c, palette[i]):
					hits[i] = hits.get(i, 0) + 1
					terrain += 1
					break
			for k in kinds:
				if _near(c, k):
					icons += 1
					break
			if _near(c, hero_c):
				hero += 1
	var mean := s / maxf(1.0, n)
	var colors := 0
	for i in hits:
		if hits[i] >= 20:
			colors += 1
	return {"var": (s2 / maxf(1.0, n) - mean * mean) * 255.0 * 255.0, "colors": colors, "terrain_px": terrain,
		"icons": icons, "hero": hero}

static func _near(a: Color, b: Color) -> bool:
	return absf(a.r - b.r) * 255.0 <= 3.5 and absf(a.g - b.g) * 255.0 <= 3.5 and absf(a.b - b.b) * 255.0 <= 3.5
