extends SceneTree
## Orbit port (lane orbit-port): the From Orbit home design's living background, for the website's
## live JavaScript port (site/explore/orbit/orbit-hero.js on lane/site-orbit). Two jobs:
##
##   bake: the design's STATIC inputs, made by the game's own code, saved bit-exact so the port does
##         not have to re-run the world generator: the planet surface map and cloud map (planet_map.gd),
##         the nebula texture (design.gd _nebula_texture, FastNoiseLite seamless images), the three ship
##         sprites (ship.gd build_side / build_end) and every shader parameter the design sets.
##           <out>/orbit-surface.png  512x256 RGB   the globe's surface map
##           <out>/orbit-sky.png      256x128 RGB   R = cloud cover, G/B = the two nebula veils (R/G)
##           <out>/orbit-ship.png     84x18 RGBA    side (0..39), nose (40..61), tail (62..83)
##           <out>/params.json        shader parameters, palette colours for the ship, layout
##   ref:  reference frames of the real design (menu, logo, version, bar and callout hidden, globe map
##         built, reveal done) at fixed loop times: <out>/ref_<W>x<H>_t<t>.png + <out>/ref_<W>x<H>.json.
##
## WINDOWED (needs a real renderer; cloud: xvfb + opengl3), e.g.
##   <godot> --path . --rendering-driver opengl3 --resolution 1920x1080 -s tools/orbit_port/orbit_ref.gd -- \
##       --mode=ref --out=DIR --times=0,7.5,60,119,180
## Tools only; never shipped in the game.

const DESIGN := preload("res://ui/home/designs/from_orbit/design.tscn")
const Ship = preload("res://ui/home/designs/from_orbit/ship.gd")
const P = preload("res://game/art/palette.gd")
const HIDE := ["_logo", "_version_label", "_kicker_label", "_name_label", "_callout", "_bar", "_button_row"]

var d: Control
var mode := "ref"
var out := "user://orbit_port"
var times: Array = [0.0, 7.5, 60.0, 119.0, 180.0]

func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		var kv: PackedStringArray = a.split("=", true, 1)
		var v := kv[1] if kv.size() > 1 else ""
		match kv[0]:
			"--mode": mode = v
			"--out": out = v
			"--times":
				times = []
				for s in v.split(","):
					times.append(float(s))
	DirAccess.make_dir_recursive_absolute(out)
	d = DESIGN.instantiate()
	root.add_child(d)
	_run.call_deferred()

func _frames(n: int) -> void:
	for i in n:
		await process_frame

func _hide_menu() -> void:
	for n in HIDE:
		var c = d.get(n)
		if c is CanvasItem:
			(c as CanvasItem).visible = false
	for b in d.get("buttons"):
		(b as Control).visible = false

static func _c(v) -> Variant:
	if v is Color:
		return [v.r, v.g, v.b, v.a]
	if v is Vector2:
		return [v.x, v.y]
	if v is Vector2i:
		return [v.x, v.y]
	if v is Vector3:
		return [v.x, v.y, v.z]
	if v is Texture2D:
		return "texture"
	return v

static func _params(mat: ShaderMaterial) -> Dictionary:
	var o := {}
	for u in mat.shader.get_shader_uniform_list():
		var n: String = u["name"]
		o[n] = _c(mat.get_shader_parameter(n))
	return o

func _run() -> void:
	await _frames(2)
	d.set_process(false)                  # the loop clock is set by hand below
	d.call("build_map_now")
	d.set("_reveal", 1.0)
	_hide_menu()
	var vs := root.get_visible_rect().size
	var tag := "%dx%d" % [vs.x, vs.y]
	print("ORBIT viewport %s k=%d globe_r=%d mode=%s" % [tag, d.get("k"), d.get("_globe_r"), mode])
	if mode == "bake":
		_bake()
		quit(0)
		return
	var states := []
	for t in times:
		d.call("_apply_state", float(t))
		_hide_menu()
		await _frames(3)
		await RenderingServer.frame_post_draw
		var p := out.path_join("ref_%s_t%s.png" % [tag, str(t)])
		root.get_texture().get_image().save_png(p)
		var ship := d.get("_ship") as Node2D
		var globe := d.get("_globe") as Control
		var st: Dictionary = d.call("state_at", float(t))
		states.append({"t": t, "png": p.get_file(), "ship_pos": _c(ship.position), "ship_view": ship.get("view"),
			"ship_facing": ship.get("facing"), "ship_shade": ship.get("shade"), "ship_front": ship.get_index() > globe.get_index(),
			"spin": st.spin, "cloud_a": st.cloud_a, "cloud_b": st.cloud_b, "sun": _c(st.sun), "orbit": st.orbit, "pulse": st.pulse})
		print("ORBIT ref %s t=%s ship=%s view=%d front=%s" % [tag, str(t), ship.position, ship.get("view"), states[-1].ship_front])
	var globe := d.get("_globe") as Control
	var info := {"viewport": _c(vs), "k": d.get("k"), "globe_r": d.get("_globe_r"), "globe_c": _c(d.get("_globe_c")),
		"globe_pos": _c(globe.position), "globe_size": _c(globe.size), "frames": states}
	var f := FileAccess.open(out.path_join("ref_%s.json" % tag), FileAccess.WRITE)
	f.store_string(JSON.stringify(info, "  "))
	f.close()
	quit(0)

func _bake() -> void:
	var map = d.get("_map")
	var surf: Image = map.color_image()
	surf.convert(Image.FORMAT_RGB8)
	surf.save_png(out.path_join("orbit-surface.png"))
	var cloud: Image = map.cloud_image()
	var gm := d.get("_globe_mat") as ShaderMaterial
	var sm := (d.get("_space") as ColorRect).material as ShaderMaterial
	var neb: Image = (sm.get_shader_parameter(&"nebula") as Texture2D).get_image()
	neb.convert(Image.FORMAT_RGBA8)
	cloud.convert(Image.FORMAT_RGBA8)
	print("ORBIT bake surface %dx%d cloud %dx%d nebula %dx%d" % [surf.get_width(), surf.get_height(), cloud.get_width(), cloud.get_height(), neb.get_width(), neb.get_height()])
	var sky := Image.create(256, 128, false, Image.FORMAT_RGB8)
	for y in 128:
		for x in 256:
			var c := cloud.get_pixel(x, y)
			var n := neb.get_pixel(x, y)
			sky.set_pixel(x, y, Color(c.r, n.r, n.g))
	sky.save_png(out.path_join("orbit-sky.png"))
	var ships := Image.create(84, 18, false, Image.FORMAT_RGBA8)
	ships.blit_rect(Ship.build_side(), Rect2i(0, 0, 40, 18), Vector2i(0, 0))
	ships.blit_rect(Ship.build_end(false), Rect2i(0, 0, 22, 18), Vector2i(40, 0))
	ships.blit_rect(Ship.build_end(true), Rect2i(0, 0, 22, 18), Vector2i(62, 0))
	ships.save_png(out.path_join("orbit-ship.png"))
	var info := {
		"globe": _params(gm),
		"space": _params(sm),
		"ship": {"TINT_NIGHT": _c(P.TINT_NIGHT), "WHITE": _c(P.WHITE), "FIRE2": _c(P.FIRE[2]), "FIRE3": _c(P.FIRE[3]),
			"FIRE4": _c(P.FIRE[4]), "HEALTH3": _c(P.HEALTH[3]), "STAMINA3": _c(P.STAMINA[3])},
		"k": d.get("k"), "globe_r": d.get("_globe_r"), "globe_c": _c(d.get("_globe_c")),
	}
	var f := FileAccess.open(out.path_join("params.json"), FileAccess.WRITE)
	f.store_string(JSON.stringify(info, "  "))
	f.close()
	print("ORBIT bake done -> %s" % out)
