extends SceneTree
## The game's own animated, code-drawn sprites (game/art/art.gd ArtSet at ART_SEED) as transparent PNG
## frame strips for the landing page, plus anim.json: frame count, frame size, fps and the game source
## (file:line) of every animation, and where each building effect sits on its building in game.
## Headless (the art is drawn into Images on the CPU):
##   <godot> --headless --path . -s tools/sprites_anim/export.gd -- --out=DIR
## Writes DIR/1x/<name>.png and DIR/2x/<name>.png (horizontal strips, frame i at x = i * frame_w; every frame
## cropped to the union of all frames' opaque pixels so the shared origin stays put), DIR/anim.json, and
## DIR/check/<building>.png (each host building cropped to its opaque pixels, to match the page's sprites).
## Also DIR/emblem/: the colony emblem (ui/theme/ui_art.gd _logo_emblem) at 1x/2x/3x and as 32/16 px favicons.
## Nothing is hand-copied: fps and frames come from the ArtSet, offsets from the game's own constants, and
## every file:line is found by searching the source, so a drifted line fails the export (exit 1).

const Art = preload("res://game/art/art.gd")
const SCALES := [1, 2]

## Animations to export: ArtSet name -> page file stem.
const ANIMS := {
	"fx/flame": "flame", "fx/mill_sails": "mill-sails", "fx/turbine_rotor": "turbine-rotor",
	"fx/fire": "fire", "fx/fire_smoke": "fire-smoke", "fx/gen_smoke": "gen-smoke",
	"fx/smelter_sparks": "smelter-sparks",
	"colonist/idle": "colonist-idle", "colonist/chop": "colonist-chop", "colonist/carry": "colonist-carry",
	"colonist/walk": "colonist-walk",
}
## Host buildings: ArtSet name -> page sprite stem (site/assets/sprites/buildings/1x/<stem>.png).
const HOSTS := {
	"building/campfire": "campfire", "building/mill": "mill", "building/wind_turbine": "wind-turbine",
	"building/coal_generator": "coal-generator", "building/smelter": "smelter",
}

var _fail := 0

func _init() -> void:
	var out := "user://sprites_anim"
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="): out = a.substr(6)
	for sc in SCALES:
		DirAccess.make_dir_recursive_absolute(out.path_join("%dx" % sc))
	DirAccess.make_dir_recursive_absolute(out.path_join("check"))
	var s = Art.build(Art.ART_SEED, false)
	var doc := {"seed": Art.ART_SEED, "units": "game art px (1x); page px = art px * scale",
		"anims": {}, "hosts": {}, "placements": []}

	for an: String in ANIMS:
		if not s.anims.has(an):
			_err("no anim " + an)
			continue
		var a: Dictionary = s.anims[an]
		var frames: Array = []
		var box := Rect2i()
		for fname in a["frames"]:
			var im: Image = s.images[fname]
			frames.append(im)
			var r := im.get_used_rect()
			box = r if box.size == Vector2i.ZERO else box.merge(r)
		var fw := box.size.x
		var fh := box.size.y
		var strip := Image.create(fw * frames.size(), fh, false, Image.FORMAT_RGBA8)
		for i in frames.size():
			var im: Image = frames[i]
			if im.get_format() != Image.FORMAT_RGBA8:
				im = im.duplicate()
				im.convert(Image.FORMAT_RGBA8)
			strip.blit_rect(im, box, Vector2i(i * fw, 0))
		var stem: String = ANIMS[an]
		for sc in SCALES:
			var img := strip.duplicate() as Image
			if sc != 1:
				img.resize(strip.get_width() * sc, strip.get_height() * sc, Image.INTERPOLATE_NEAREST)
			img.save_png(out.path_join("%dx/%s.png" % [sc, stem]))
		var o: Vector2i = s.origins[a["frames"][0]]
		doc.anims[an] = {
			"file": stem + ".png", "frames": frames.size(), "frame_w": fw, "frame_h": fh,
			"fps": a["fps"], "loop": a["loop"], "cycle_s": snappedf(frames.size() / float(a["fps"]), 0.0001),
			"origin": [o.x - box.position.x, o.y - box.position.y],
			"source": _find_any(["game/art/recipes", "game/art"], "add_anim(\"%s\"" % an),
		}

	for hn: String in HOSTS:
		var im: Image = s.images[hn]
		var r := im.get_used_rect()
		var o: Vector2i = s.origins[hn]
		im.get_region(r).save_png(out.path_join("check/%s.png" % HOSTS[hn]))
		doc.hosts[hn] = {"page_sprite": "buildings/1x/%s.png" % HOSTS[hn], "w": r.size.x, "h": r.size.y,
			"origin": [o.x - r.position.x, o.y - r.position.y]}

	# Where each effect sits: the effect's origin goes at (host origin + at), as in game (a child node at
	# `position = at` of the host Sprite2D, whose local (0, 0) is the host's origin; both centered = false,
	# offset = -origin). `under` = drawn first among the host's effects.
	var bc: Dictionary = load("res://game/art/recipes/buildings.gd").get_script_constant_map()
	var ic: Dictionary = load("res://game/art/recipes/industry.gd").get_script_constant_map()
	var vc: Dictionary = load("res://game/industry_view.gd").get_script_constant_map()
	var flame_at := Vector2i(0, -15)
	_place(doc, "building/campfire", "fx/flame", flame_at, 1.0, false, "when built",
		_find("game/colony_view.gd", "f.position = Vector2(0, -15)"))
	_place(doc, "building/mill", "fx/mill_sails", Vector2i(bc["MILL_HUB"]), 1.0, false, "when built",
		_find("game/art/recipes/buildings.gd", "const MILL_HUB") + " (used " + _find("game/colony_view.gd", "m.position = Vector2(_mill_hub)") + ")")
	_place(doc, "building/wind_turbine", "fx/turbine_rotor", Vector2i(ic["TURBINE_HUB"]), 1.0, false,
		"speed_scale = wind % / 100 (Power.wind_pct_at: 50..150 % over a 240 s swing, 200 % in a storm), stopped while burning",
		_find("game/art/recipes/industry.gd", "const TURBINE_HUB") + " (used " + _find("game/industry_view.gd", "_anim(\"fx/turbine_rotor\"") + ")")
	_place(doc, "building/coal_generator", "fx/gen_smoke", Vector2i(vc["GEN_STACK"]), 1.0, false,
		"while fuelled and powering",
		_find("game/industry_view.gd", "const GEN_STACK") + " (used " + _find("game/industry_view.gd", "\"fx/gen_smoke\", GEN_STACK") + ")")
	_place(doc, "building/smelter", "fx/gen_smoke", Vector2i(vc["SMELTER_STACK"]) + Vector2i(0, 1), 1.0, true,
		"while working; under the sparks",
		_find("game/industry_view.gd", "\"fx/gen_smoke\", SMELTER_STACK + Vector2(0, 1)"))
	_place(doc, "building/smelter", "fx/smelter_sparks", Vector2i(vc["SMELTER_STACK"]), 1.0, false,
		"while working",
		_find("game/industry_view.gd", "const SMELTER_STACK") + " (used " + _find("game/industry_view.gd", "\"fx/smelter_sparks\", SMELTER_STACK") + ")")
	var spots: Array = vc["FIRE_SPOTS"]
	var fs := []
	for sz in range(1, spots.size()):
		fs.append({"size": sz, "fire": _v(spots[sz][0]), "smoke": _v(spots[sz][1])})
	doc["fire_spots"] = {"note": "any burning building of footprint size N (max of w, h; spots scale by w/N, h/N); smoke under flames; speed_scale 0.9..1.14 (fire), 0.85..1.05 (smoke)",
		"source": _find("game/industry_view.gd", "const FIRE_SPOTS"), "spots": fs}

	# The colony's emblem (the sprout planet left of the game's logo): 1x/2x/3x on its own 40x48 canvas, and
	# favicons: its opaque pixels fit into 32x32 / 16x16 with nearest-neighbour, centred on a transparent square.
	var em: Image = load("res://ui/theme/ui_art.gd")._logo_emblem()
	if em.get_format() != Image.FORMAT_RGBA8:
		em.convert(Image.FORMAT_RGBA8)
	DirAccess.make_dir_recursive_absolute(out.path_join("emblem"))
	for sc in [1, 2, 3]:
		var e2 := em.duplicate() as Image
		if sc != 1:
			e2.resize(em.get_width() * sc, em.get_height() * sc, Image.INTERPOLATE_NEAREST)
		e2.save_png(out.path_join("emblem/emblem-%dx.png" % sc))
	var er := em.get_used_rect()
	var body := em.get_region(er)
	for side in [32, 16]:
		var k := minf(float(side) / er.size.x, float(side) / er.size.y)
		var fw := maxi(1, roundi(er.size.x * k))
		var fh := maxi(1, roundi(er.size.y * k))
		var b2 := body.duplicate() as Image
		b2.resize(fw, fh, Image.INTERPOLATE_NEAREST)
		var sq := Image.create(side, side, false, Image.FORMAT_RGBA8)
		sq.blit_rect(b2, Rect2i(0, 0, fw, fh), Vector2i((side - fw) / 2, (side - fh) / 2))
		sq.save_png(out.path_join("emblem/favicon-%d.png" % side))
	doc["emblem"] = {"w": em.get_width(), "h": em.get_height(), "used": [er.position.x, er.position.y, er.size.x, er.size.y],
		"source": _find("ui/theme/ui_art.gd", "static func _logo_emblem")}
	print("EMBLEM %dx%d used=%s src=%s" % [em.get_width(), em.get_height(), er, doc.emblem.source])

	var f := FileAccess.open(out.path_join("anim.json"), FileAccess.WRITE)
	f.store_string(JSON.stringify(doc, "  ", false) + "\n")
	f.close()
	for an: String in doc.anims:
		var d: Dictionary = doc.anims[an]
		print("ANIM %s frames=%d %dx%d fps=%s origin=%s src=%s" % [an, d.frames, d.frame_w, d.frame_h, d.fps, d.origin, d.source])
	for p: Dictionary in doc.placements:
		print("PLACE %s on %s at %s src=%s" % [p.fx, p.host, p.at, p.source])
	print("ANIM export: %d anims, %d failures -> %s" % [doc.anims.size(), _fail, out])
	quit(1 if _fail > 0 else 0)

func _place(doc: Dictionary, host: String, fx: String, at: Vector2i, _speed: float, under: bool, when: String, src: String) -> void:
	var h: Dictionary = doc.hosts[host]
	var a: Dictionary = doc.anims[fx]
	# top-left of the effect's frame box relative to the top-left of the host's cropped page sprite (1x px)
	var left: int = h.origin[0] + at.x - a.origin[0]
	var top: int = h.origin[1] + at.y - a.origin[1]
	doc.placements.append({"host": host, "fx": fx, "at": [at.x, at.y], "under": under, "when": when,
		"frame_left": left, "frame_top": top, "source": src})

func _v(arr: Array) -> Array:
	var r := []
	for p: Vector2 in arr:
		r.append([p.x, p.y])
	return r

func _err(m: String) -> void:
	_fail += 1
	push_error("ANIM " + m)

## "path:line" of the first line containing `needle` (1-based), or fails the export.
func _find(path: String, needle: String) -> String:
	var f := FileAccess.open("res://" + path, FileAccess.READ)
	if f != null:
		var n := 0
		while not f.eof_reached():
			n += 1
			if f.get_line().contains(needle):
				return "%s:%d" % [path, n]
	_err("source not found: %s in %s" % [needle, path])
	return "?"

func _find_any(dirs: Array, needle: String) -> String:
	for d: String in dirs:
		var da := DirAccess.open("res://" + d)
		if da == null:
			continue
		var files := Array(da.get_files())
		files.sort()
		for fn: String in files:
			if not fn.ends_with(".gd"):
				continue
			var f := FileAccess.open("res://%s/%s" % [d, fn], FileAccess.READ)
			var n := 0
			while not f.eof_reached():
				n += 1
				if f.get_line().contains(needle):
					return "%s/%s:%d" % [d, fn, n]
	_err("source not found: " + needle)
	return "?"
