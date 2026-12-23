extends RefCounted
## v0.2.4 LV-E: the ground never glows at night (auto-discovered by tests/run_tests.gd). Below 1x zoom the grade matches
## a window of colours, and beach sand passes it; game/key_mask.gd says where a keyed pixel really is. Checked here: the
## mask is lit on every keyed pixel of a level sprite and off everywhere else, so no ground colour, or blend of two
## (what mipmaps make), can glow, while the key colours still do; and it is rebuilt only on a change.

const Art = preload("res://game/art/art.gd")
const LL = preload("res://game/art/levels_ladder.gd")
const LevelsView = preload("res://game/levels_view.gd")
const KeyMask = preload("res://game/key_mask.gd")
const Grade = preload("res://game/art/grade.gd")
const P = preload("res://game/art/palette.gd")
const VS := Vector2(1280, 720)
const FOOT := Vector2(1600, 1599)      # like _building_foot: a tile edge, less one px in y

class FakeView extends Node2D:
	var art
	var _bld := {}
	var _ags := {}
	var ghost_kind := ""
	var ghost_tile := Vector2i.ZERO
	var hero_node: Node2D = null
	var zoom := 0.5
	var origin := Vector2.ZERO

	func _tile_pos(tx: int, ty: int) -> Vector2:
		return Vector2(tx * 32, ty * 32)

## grade.gdshader keyed() with key_exact = 0 (below 1x).
static func keyed_far(c: Color) -> float:
	var lc := 0.299 * c.r + 0.587 * c.g + 0.114 * c.b
	var cc := Vector3(c.r, c.g, c.b) / maxf(lc, 0.05)
	var best := 0.0
	for k: Color in P.KEYED:
		var lk := maxf(0.299 * k.r + 0.587 * k.g + 0.114 * k.b, 0.05)
		var d := cc.distance_to(Vector3(k.r, k.g, k.b) / lk)
		best = maxf(best, (1.0 - smoothstep(0.05, 0.09, d)) * (1.0 - smoothstep(0.10, 0.18, absf(lc - lk))))
	return best

## Every colour of every ground tile set, and the half and quarter blends of colours that lie side by side in one.
static func ground_colours(s) -> Dictionary:
	var out := {}
	for src: Image in s.ground_images:
		var im: Image = src.duplicate()
		im.clear_mipmaps()
		im.convert(Image.FORMAT_RGBA8)
		var d := im.get_data().to_int32_array()
		var w := im.get_width()
		var pairs := {}
		for i in range(w, d.size()):
			for j: int in [i - 1, i - w]:
				if d[i] != d[j]:
					pairs[Vector2i(d[i], d[j])] = true
			out[d[i] & 0xFFFFFF] = true
		for pr: Vector2i in pairs:
			for f: float in [0.25, 0.5, 0.75]:
				var c := _col(pr.x).lerp(_col(pr.y), f)
				out[c.r8 | (c.g8 << 8) | (c.b8 << 16)] = true
	return out

static func _col(v: int) -> Color:
	return Color8(v & 0xFF, (v >> 8) & 0xFF, (v >> 16) & 0xFF)

func _tower(lvw, view, b: Dictionary, foot: Vector2) -> Dictionary:
	var k: String = lvw.key(b)
	lvw.flush()
	k = lvw.key(b)
	var e := {"key": k, "s": view.art.make_sprite(k), "lk": -1, "wt": "", "sc": null, "cut": null, "oy": 0, "tall": 0}
	e.s.position = foot
	view.add_child(e.s)
	view._bld[b.id] = e
	lvw.made(b, e, -1, false, foot)
	return e

func test_key_mask_shader_lights_nothing_outside_it(t) -> void:
	var src := FileAccess.get_file_as_string("res://game/art/grade.gdshader")
	var body := src.substr(src.find("void fragment()"))
	t.check(body.count("keyed(") == 2, "grade.gdshader calls keyed() %d times, 2 are behind the mask" % body.count("keyed("))
	t.check(body.contains("kem = kz > 0.75 ? keyed(c, l, kc) : 0.0;"), "the pixel's own key match is not behind the mask")
	t.check(body.contains("key_inv, 0.0).r < 0.75) {\n					continue;"), "a halo tap is not behind the mask")
	for k: Color in P.KEYED:
		t.check(keyed_far(k) > 0.99, "key colour %s no longer matches zoomed out" % k.to_html(false))

func scene_test_key_mask_ground_stays_dark(t) -> void:
	var view := FakeView.new()
	view.art = Art.build(Art.ART_SEED, true)
	t.root.add_child(view)
	var lvw = LevelsView.new(view)
	lvw.attach(view)
	var ground := ground_colours(view.art)
	for i in 3:                    # map.gdshader's fog paper (unexplored land): it lit up as a whole below 1x
		for j in 3:
			for f: float in [0.0, 0.25, 0.5, 0.75]:
				var pc: Color = P.PARCHMENT[i].lerp(P.PARCHMENT[j], f)
				ground[pc.r8 | (pc.g8 << 8) | (pc.b8 << 16)] = true
	var hot := 0
	for v: int in ground:
		if keyed_far(_col(v)) > 0.0:
			hot += 1
	print("KEYMASK %d ground colours and blends, %d pass the zoomed-out colour window (the mask must stop them)" % [ground.size(), hot])
	t.check(ground.size() > 20, "only %d ground colours read" % ground.size())
	var b := {"id": 7, "kind": "stone_house", "done": true, "lv": 6, "x": 98, "y": 97, "w": 3, "h": 3}
	var e := _tower(lvw, view, b, FOOT)
	t.check(String(e.key) == "lv/homes_6", "homes L6 drew %s" % e.key)
	var im: Image = view.art.images[e.key]
	var o: Vector2i = view.art.origin(e.key)
	var keys := KeyMask.key_pixels(im)
	t.check(keys.size() > 20, "homes_6 has %d keyed px" % keys.size())
	var mat := ShaderMaterial.new()
	mat.shader = load("res://game/art/grade.gdshader")
	Grade.set_keys(mat)
	mat.set_shader_parameter("keyed_on", 0)
	lvw.feed_mask(mat, FOOT, 1.0, VS)
	t.check(lvw.mask.rebuilds == 0, "the mask was built by day")
	mat.set_shader_parameter("keyed_on", 1)
	for zoom: float in [3.0, 2.0, 1.0, 0.5, 0.25]:
		lvw.feed_mask(mat, FOOT, zoom, VS)
		var m: KeyMask = lvw.mask
		var dark := 0
		var on := []                 # the keyed px on screen (at 2x and 3x the tower's top is above it)
		for p in keys:
			var d := (Vector2(p - o) + Vector2(0.5, 0.5)).abs() * zoom
			if d.x < VS.x * 0.5 and d.y < VS.y * 0.5:
				on.append(p)
		t.check(on.size() > 20, "%d keyed px on screen at %sx" % [on.size(), zoom])
		for p in on:
			if m.at_px(FOOT + Vector2(p - o) + Vector2(0.5, 0.5)) < 1.0:
				dark += 1
		t.check(dark == 0, "%d of %d keyed px are outside the mask at %sx" % [dark, on.size(), zoom])
		# Everything lit lies within the stamp's reach of a keyed px; the rest of the window (all the ground) is 0.
		var near := {}
		for p in keys:
			near[Vector2i(((FOOT + Vector2(p - o)) / 4.0).floor())] = true
		var far := 0
		var lit := 0
		var reach := (m.cell + KeyMask.HALO) / 4 + 1
		for y in m.size.y:
			for x in m.size.x:
				if m.img.get_pixel(x, y).r == 0.0:
					continue
				lit += 1
				var c4 := (m.org + Vector2i(x, y)) * m.cell / 4
				var ok := false
				for dy in range(-reach, reach + 1):
					for dx in range(-reach, reach + 1):
						if near.has(c4 + Vector2i(dx, dy)):
							ok = true
				if not ok:
					far += 1
		t.check(lit > 0 and far == 0, "at %sx %d of %d lit cells are nowhere near a keyed px" % [zoom, far, lit])
		# The window covers the screen, and the shader's numbers point at the same place as at_px.
		var ko: Vector2 = mat.get_shader_parameter("key_org")
		var ki: Vector2 = mat.get_shader_parameter("key_inv")
		var u0 := -ko * ki
		var u1 := (VS - ko) * ki
		t.check(u0.x > 0.0 and u0.y > 0.0 and u1.x < 1.0 and u1.y < 1.0, "the mask does not cover the screen at %sx" % zoom)
		if on.is_empty():
			continue
		var q := (Vector2(on[0] - o) + Vector2(0.5, 0.5)) * zoom + VS * 0.5
		var px := Vector2i(((q - ko) * ki * Vector2(m.size)).floor())
		t.check(is_equal_approx(m.img.get_pixelv(px).r, 1.0), "the shader looks up another cell at %sx" % zoom)
	view.queue_free()

func scene_test_key_mask_rebuilds_only_on_change(t) -> void:
	var view := FakeView.new()
	view.art = Art.build(Art.ART_SEED, true)
	t.root.add_child(view)
	var lvw = LevelsView.new(view)
	lvw.attach(view)
	var b := {"id": 7, "kind": "stone_house", "done": true, "lv": 6, "x": 98, "y": 97, "w": 3, "h": 3}
	var e := _tower(lvw, view, b, FOOT)
	var mat := ShaderMaterial.new()
	mat.shader = load("res://game/art/grade.gdshader")
	mat.set_shader_parameter("keyed_on", 1)
	var m: KeyMask = lvw.mask
	for i in 6:
		lvw.track(b, e, FOOT)
		lvw.end(0.016)
		lvw.feed_mask(mat, FOOT + Vector2(i * 8, 0), 1.0, VS)
	t.check(m.rebuilds == 1, "%d mask rebuilds over six frames of a slow pan" % m.rebuilds)
	lvw.feed_mask(mat, FOOT + Vector2(900, 0), 1.0, VS)
	t.check(m.rebuilds == 2, "the camera left the window and the mask stayed")
	lvw.feed_mask(mat, FOOT, 1.0, VS)
	var n := m.rebuilds
	var o: Vector2i = view.art.origin(e.key)
	var top := KeyMask.key_pixels(view.art.images[e.key])[0]
	var top_px := FOOT + Vector2(top - o) + Vector2(0.5, 0.5)
	t.check(m.at_px(top_px) == 1.0, "the top window is not lit")
	lvw.fade.set_cut(true)
	lvw.end(0.0)
	lvw.feed_mask(mat, FOOT, 1.0, VS)
	t.check(e.cut != null and top.y < int(e.cut) - 12, "the cut does not take the top window (row %d, cut %s)" % [top.y, e.cut])
	t.check(m.rebuilds == n + 1 and m.at_px(top_px) == 0.0, "the cut-away tower's top still lights the ground behind it")
	lvw.fade.set_cut(false)
	lvw.end(0.0)
	b["up"] = 7
	b["up_prog"] = 0
	lvw.track(b, e, FOOT)
	lvw.feed_mask(mat, FOOT, 1.0, VS)
	t.check(e.sc != null and e.sc.lights().size() == 3, "no crane lights on the L6 -> L7 upgrade")
	for r: Rect2 in e.sc.lights():
		t.check(m.at_px(FOOT + r.get_center()) == 1.0, "a crane light at %s is outside the mask" % r)
	lvw.freed(7)
	e.s.queue_free()
	lvw.feed_mask(mat, FOOT, 1.0, VS)
	t.check(m.at_px(top_px) == 0.0, "a removed tower still lights the ground")
	view.queue_free()

## The shader picks the one key colour a pixel could match by a few splits, then measures the distance to that one. That
## is right only while every split stays further from each key colour than the match reaches: a pixel within reach of a
## key must be sent to that key. Read from the shader's own text, so a new split or a new key colour is checked too.
func test_key_mask_splits_clear_every_key(t) -> void:
	var src := FileAccess.get_file_as_string("res://game/art/grade.gdshader")
	t.check(src.contains("return distance(c, kc) < 0.025"), "the exact match no longer reaches 0.025: change it here too")
	t.check(src.contains("smoothstep(0.05, 0.09, distance(cc, key_ch[i]))"), "the zoomed-out match no longer reaches 0.09: change it here too")
	_splits_clear(t, src, "rgb_key", 0.025, false)
	_splits_clear(t, src, "chroma_key", 0.09, true)

func _splits_clear(t, src: String, fn: String, reach: float, chroma: bool) -> void:
	var a := src.find("int %s(vec3 c) {" % fn)
	t.check(a >= 0, "grade.gdshader has no %s()" % fn)
	if a < 0:
		return
	a = src.find("return", a) + 6
	var re := RegEx.create_from_string("c\\.[rgb]|[0-9.]+|[()?:<]")
	var tok: Array[String] = []
	for m in re.search_all(src.substr(a, src.find(";", a) - a)):
		tok.append(m.get_string())
	var tree = _tern(tok)
	t.check(tok.is_empty(), "%s: could not read the splits, left over: %s" % [fn, tok])
	for i in P.KEYED.size():
		var k: Color = P.KEYED[i]
		var v := Vector3(k.r, k.g, k.b)
		if chroma:
			v /= 0.299 * k.r + 0.587 * k.g + 0.114 * k.b
		var n = tree
		var room := INF
		while n is Dictionary:
			var x: float = v["rgb".find(n.ch)]
			room = minf(room, absf(x - n.at))
			n = n.yes if x < n.at else n.no
		t.check(int(n) == i, "%s sends key %d (%s) to key %s" % [fn, i, k.to_html(false), n])
		t.check(room > reach, "%s: key %d (%s) is %.3f from a split, its match reaches %.3f" % [fn, i, k.to_html(false), room, reach])

## "c.g < 0.68 ? A : B", brackets allowed, a number = a key. {ch, at, yes, no} or the key as an int; eats the tokens.
func _tern(tok: Array[String]):
	if tok.is_empty():
		return -1
	var x: String = tok.pop_front()
	if x == "(":
		var inner = _tern(tok)
		tok.pop_front()                  # )
		return inner
	if not x.begins_with("c."):
		return x.to_int()
	tok.pop_front()                      # <
	var at := String(tok.pop_front()).to_float()
	tok.pop_front()                      # ?
	var yes = _tern(tok)
	tok.pop_front()                      # :
	var no = _tern(tok)
	return {"ch": x[2], "at": at, "yes": yes, "no": no}
