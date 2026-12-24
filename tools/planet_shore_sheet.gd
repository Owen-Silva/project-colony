extends SceneTree
## Lane planet-shore: a small lake (left and below: its shore; right and above: open ground; a wood and rock beside it) in
## every landscape and every ground x water palette, drawn by the real terrain and grade shaders, close and far out, by day
## and by night. Whoever changes a palette or the rule that keeps water off the land looks at these.
##   <godot> --path . --rendering-driver opengl3 -s tools/planet_shore_sheet.gd -- --no-title --out=shots [--tag=now]
## Writes <tag>_<view>_<set>.png (rows = the set's landscapes, columns = g0w0 g0w1 g0w2 g0w3 g1w0 ...) and prints
## SHORE lines (the mean colours the pictures come from) and SHOREHOME lines (a digest of the home looks, palette 0).
const Look = preload("res://tests/planet_shore_look.gd")
const LookTest = preload("res://tests/test_planet_look.gd")
const Biomes = preload("res://sim/biomes/biome_defs.gd")
const Night = preload("res://game/night_overlay.gd")
const Art = preload("res://game/art/art.gd")
const TM = preload("res://game/art/terrain_material.gd")
const Bake = preload("res://game/art/biome_bake.gd")
const T = preload("res://sim/defs.gd").Terrain

const CW := 320
const CH := 224
const CLOSE := ["ffggggggggrr", "fffggggggrrr", "ffgssswwggrr", "fggswwwwwggg", "gggswwwwwwgg", "ggsswwwwwsgg",
	"ggssswwwssgg", "gggsssssssgg", "gggggssggggg"]
const TILES := {"g": T.GRASS, "f": T.FOREST, "r": T.ROCK, "s": T.SAND, "w": T.WATER}
const FAR := 8              # the far picture: 1/8 zoom, 4 px a tile

var out := "shots"
var tag := "now"
var _vp := {}               # "" / "far" -> SubViewport
var _spr := {}              # "" / "far" -> [Sprite2D per landscape]
var _grade: Array = []

func _initialize() -> void:
	for a: String in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			out = a.trim_prefix("--out=")
		elif a.begins_with("--tag="):
			tag = a.trim_prefix("--tag=")
	DirAccess.make_dir_recursive_absolute(out)
	_go()

func _go() -> void:
	await process_frame
	var most := 0
	for ids: Array in Look.GROUPS:
		most = maxi(most, ids.size())
	for far in ["", "far"]:
		var vp := SubViewport.new()
		vp.size = Vector2i(CW, CH * most)
		vp.disable_3d = true
		vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
		_spr[far] = []
		for i in most:
			var s := Sprite2D.new()
			s.centered = false
			s.region_enabled = true
			s.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
			s.position = Vector2(0, CH * i)
			vp.add_child(s)
			_spr[far].append(s)
		var r := ColorRect.new()
		r.size = Vector2(vp.size)
		var m := ShaderMaterial.new()
		m.shader = load("res://game/art/grade.gdshader")
		m.set_shader_parameter("vignette", 0.0)
		m.set_shader_parameter("view_size", r.size)
		r.material = m
		_grade.append(m)
		vp.add_child(r)
		root.add_child(vp)
		_vp[far] = vp
	var far_map := _far_map()
	for n in Look.GROUPS.size():
		var ids: Array = Look.GROUPS[n]
		var sheets := {}
		for v in ["day", "night", "far", "farnight"]:
			sheets[v] = Image.create_empty(CW * 12, CH * ids.size(), false, Image.FORMAT_RGB8)
		for g in 3:
			for w in 4:
				var p = Look.bake(ids, g, w)
				if g == 0 and w == 0:
					print("SHOREHOME %d looks %d extras %d" % [n, LookTest.looks_hash(p), hash(p.extras)])
				_show(p, ids, CLOSE, "", 1.0)
				_show(p, ids, far_map, "far", 1.0 / FAR)
				for t in ["day", "night"]:
					_sky(Look.NOON if t == "day" else Look.MIDNIGHT)
					for i in 2:
						await process_frame
					await RenderingServer.frame_post_draw
					for far in ["", "far"]:
						var im: Image = (_vp[far] as SubViewport).get_texture().get_image()
						im.convert(Image.FORMAT_RGB8)
						var v: String = t if far == "" else ("far" if t == "day" else "farnight")
						(sheets[v] as Image).blit_rect(im, Rect2i(0, 0, CW, CH * ids.size()), Vector2i(CW * (g * 4 + w), 0))
				for b: int in ids:
					_numbers(p, b, g, w)
		for v in sheets:
			(sheets[v] as Image).save_png(out.path_join("%s_%s_%d.png" % [tag, v, n]))
			print("SHORESHEET %s_%s_%d.png" % [tag, v, n])
	quit()

func _sky(t: int) -> void:
	for m: ShaderMaterial in _grade:
		m.set_shader_parameter("tint", Night.tint_at(t))
		m.set_shader_parameter("darkness", Night.darkness_at(t) * Night.MAX_DARK)
		m.set_shader_parameter("night_col", Night.SKY_NIGHT[0])

func _show(p, ids: Array, map: Array, far: String, zoom: float) -> void:
	var mat := TM.make(Art.get_set(), zoom, p.rows, p.kinds, p.extras)
	for i in _spr[far].size():
		var s: Sprite2D = _spr[far][i]
		s.visible = i < ids.size()
		if not s.visible:
			continue
		var rows: Array = []
		for line: String in map:
			var r: Array = []
			for c in line:
				r.append(p.mat(p.row_of[ids[i]], TILES[c]))
			rows.append(r)
		s.texture = TM.id_texture(rows)
		s.region_rect = Rect2(1, 1, rows[0].size() - 2, rows.size() - 2)
		s.scale = Vector2.ONE * 32.0 * zoom
		s.material = mat

## 80 x 56 tiles (and the one tile border the shader reads): lakes with shores, ponds, a stream with none, woods, rock.
func _far_map() -> Array:
	var h := FastNoiseLite.new()
	h.seed = 5
	h.frequency = 0.035
	var f := FastNoiseLite.new()
	f.seed = 11
	f.frequency = 0.06
	var out_rows: Array = []
	for y in 58:
		var line := ""
		for x in 82:
			var v := h.get_noise_2d(x, y)
			var k := f.get_noise_2d(x, y)
			var stream := absf(y - 14.0 - 6.0 * sin(x * 0.11)) < 1.0
			line += "w" if v < -0.16 or stream else "s" if v < -0.08 else "f" if k > 0.22 else "r" if k < -0.3 else "g"
		out_rows.append(line)
	return out_rows

func _numbers(p, b: int, g: int, w: int) -> void:
	var l := []
	for t in [T.WATER, T.SAND, T.GRASS, T.FOREST, T.ROCK, T.MOUNTAIN]:
		l.append(Look.mean(p, b, t).to_html(false))
	var x: Dictionary = p.extras[p.row_of[b]]
	var row: Array = p.rows[p.mat(p.row_of[b], T.WATER)]
	var im: Image = Art.get_set().ground_images[Art.get_set().ground_layer(row[0])]
	var n := {}
	for yy in range(0, im.get_height(), 2):
		for xx in range(0, im.get_width(), 2):
			var c := im.get_pixel(xx, yy).to_html(false)
			n[c] = n.get(c, 0) + 1
	var by := n.keys()
	by.sort_custom(func(a, c): return n[a] > n[c])
	var ramp := []
	for c in by.slice(0, 8):
		ramp.append("%s:%.3f" % [c, n[c] * 4.0 / (im.get_width() * im.get_height())])
	print("SHORE %s g%d w%d %s shallow %s foam %s edge %s layer %s ramp %s" % [Biomes.key(b), g, w, " ".join(l),
		(x.shallow as Color).to_html(false) if x.has("shallow") else "-", (x.foam as Color).to_html(false) if x.has("foam") else "-",
		(row[4] as Color).to_html(false), row[0], ",".join(ramp)])
