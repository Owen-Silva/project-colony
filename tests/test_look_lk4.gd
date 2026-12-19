extends RefCounted
## Look-lk4: other civs' settlements and the ports light only real glass, flame and lamps at night.
## Civs: civ_layer's emissive redraw reads civ_art's glow mask ("glow" image, same layout as the atlas) inside
## each window rect and 10x9 fire box; before lk4 it redrew the whole rect of day pixels, so 13 of 197 lit civ
## sprites lit caps, stalks or walls as glass (0.12) and 94 lit bright non-glass tones.
## Ports: the .glow (+ the airport's .beacon) sprite sits on the night grade; any of its pixels at alpha >= 0.5
## over an opaque prop or ground pixel must be over a lamp: glass, flame, a lens or a light (365 px were not).

const P = preload("res://game/art/palette.gd")
const Art = preload("res://game/art/art.gd")
const CA = preload("res://game/art/civ_art.gd")
const CD = preload("res://sim/civs/civ_defs.gd")
const TBA = preload("res://game/art/transport_building_art.gd")
const TR = preload("res://game/art/recipes/transport.gd")

static var _gc := {}

## grade.gdshader glass() at tolerance `tol` (as tests/test_look_lk2b.gd).
static func _glass(c: Color, tol: float) -> float:
	if c.a < 0.5:
		return 0.0
	var key: int = c.to_rgba32() * 1000 + int(tol * 1000.0)
	if _gc.has(key):
		return _gc[key]
	var n := Vector3(c.r, c.g, c.b) / maxf(c.r, 0.05)
	var d := 9.0
	for k: Color in [P.FIRE[2], P.FIRE[3], P.FIRE[4]]:
		d = minf(d, n.distance_to(Vector3(k.r, k.g, k.b) / k.r))
	var g := (1.0 - smoothstep(tol * 0.6, tol, d)) * smoothstep(0.30, 0.55, c.r)
	_gc[key] = g
	return g

static func _word(c: Color) -> int:
	return c.to_rgba32() | 0xff

## The bands civ_layer lights for one civ sprite: its window rects and a 10x9 box round each fire point.
static func _civ_bands(e: Dictionary) -> Array:
	var r: Rect2i = e["rect"]
	var out: Array = []
	for w: Rect2i in e.get("windows", []):
		out.append(["win", w])
	for lp: Vector2i in e.get("lights", []):
		var fe := Rect2i(lp - Vector2i(5, 7), Vector2i(10, 9)).intersection(Rect2i(Vector2i.ZERO, r.size))
		if fe.has_area():
			out.append(["fire", fe])
	return out

func test_look_lk4_civ_glow_lights_only_glass_and_flame(t) -> void:
	var bands := 0
	var dark := 0
	var sprites := 0
	for st in CD.STYLES.size():
		var id: String = CD.STYLES[st]["id"]
		var d: Dictionary = CA.build_style(st)
		t.check(d.has("glow") and (d["glow"] as Image).get_size() == (d["image"] as Image).get_size(),
			"%s: the glow mask has the atlas's layout" % id)
		if not d.has("glow"):
			continue
		var keys := {}
		for g: Color in CA._glass({"id": id}):
			keys[_word(g)] = true
		for f: Color in P.FIRE:
			keys[_word(f)] = true
		for w: Color in [P.GLOW, P.WHITE]:
			keys[_word(w)] = true
		var glow: Image = d["glow"]
		var day: Image = d["image"]
		var names: Array = d["sprites"].keys()
		names.sort()
		for name: String in names:
			var e: Dictionary = d["sprites"][name]
			var bl := _civ_bands(e)
			if bl.is_empty():
				continue
			sprites += 1
			var r: Rect2i = e["rect"]
			var l7 := 0
			var l12 := 0
			var off := 0
			var moved := 0
			var lit_all := 0
			for b: Array in bl:
				var band: Rect2i = b[1]
				var lit := 0
				for y in range(band.position.y, band.end.y):
					for x in range(band.position.x, band.end.x):
						var p := r.position + Vector2i(x, y)
						var c := glow.get_pixel(p.x, p.y)
						if c.a < 0.5:
							continue
						lit += 1
						if not keys.has(_word(c)):
							off += 1
							l7 += 1 if _glass(c, 0.07) > 0.3 else 0
							l12 += 1 if _glass(c, 0.12) > 0.3 else 0
						if _word(day.get_pixel(p.x, p.y)) != _word(c):
							moved += 1
				bands += 1
				lit_all += lit
				if lit == 0:
					dark += 1
					print("    look-lk4: %s %s %s band %s has no lit pixel" % [id, name, b[0], band])
			t.check(l7 == 0 and l12 == 0, "%s %s glow lights no false glass (%d px at 0.07, %d at 0.12)" % [id, name, l7, l12])
			t.check(off == 0, "%s %s glow holds only glass and flame tones (%d px other)" % [id, name, off])
			t.check(moved == 0, "%s %s glow lights the glass where it is drawn (%d px differ from day)" % [id, name, moved])
			t.check(lit_all > 0, "%s %s still lights its glass at night (%d px)" % [id, name, lit_all])
	t.check(sprites >= 150, "every style has lit sprites (%d)" % sprites)
	t.check(dark == 0, "every civ window and fire band lights at least one pixel (%d of %d dark)" % [dark, bands])
	print("    look-lk4: civ %d lit sprites, %d bands, %d dark" % [sprites, bands, dark])

## [glow name, base names] of every port night-light sprite.
static func _port_glows(s) -> Array:
	var out: Array = []
	var names: Array = TBA.keys()
	for rp: Array in TBA.runway_parts():
		if not names.has(rp[0]):
			names.append(rp[0])
	for n: String in names:
		for suf: String in [".glow", ".beacon"]:
			if s.images.has(n + suf):
				var bases: Array = [n]
				if s.images.has(n + ".shadow"):
					bases.append(n + ".shadow")
				out.append([n + suf, bases])
	return out

func test_look_lk4_port_lights_sit_on_lamps(t) -> void:
	var s = Art.get_set()
	var lamp := {}
	for c: Color in [TR.GLASS, TR.GLASS_HI, P.FIRE[1], P.FIRE[2], P.FIRE[3], P.FIRE[4], P.WHITE, P.GLOW, TR.TAXI_BLUE,
			TR.BEACON_RED, TR.GREEN_LIGHT]:
		lamp[_word(c)] = true
	var gl := _port_glows(s)
	t.check(gl.size() >= 13, "every port and runway row has a night-light sprite (%d)" % gl.size())
	t.check(s.images.has("building/airport.beacon"), "the airport tower has its beacon")
	var total_off := 0
	for g: Array in gl:
		var gn: String = g[0]
		var gi: Image = s.images[gn]
		var go: Vector2i = s.origins[gn]
		var lit := 0
		var l7 := 0
		var l12 := 0
		var off := 0
		for y in gi.get_height():
			for x in gi.get_width():
				var gc := gi.get_pixel(x, y)
				if gc.a < 0.5:
					continue
				lit += 1
				var rel := Vector2i(x, y) - go
				var under := Color(0, 0, 0, 0)
				for bn: String in g[1]:
					var bi: Image = s.images[bn]
					var bp: Vector2i = rel + s.origins[bn]
					if bp.x >= 0 and bp.y >= 0 and bp.x < bi.get_width() and bp.y < bi.get_height():
						var bc := bi.get_pixel(bp.x, bp.y)
						if bc.a >= 0.5:
							under = bc
							break
				if under.a < 0.5 or lamp.has(_word(under)):
					continue
				off += 1
				l7 += 1 if _glass(under, 0.07) > 0.3 else 0
				l12 += 1 if _glass(under, 0.12) > 0.3 else 0
		total_off += off
		t.check(lit > 0, "%s lights something (%d px)" % [gn, lit])
		t.check(l7 == 0 and l12 == 0, "%s lights no false glass (%d px at 0.07, %d at 0.12)" % [gn, l7, l12])
		t.check(off == 0, "%s lights only lamps, lenses and glass (%d px over a post, wall or ground)" % [gn, off])
	print("    look-lk4: %d port light sprites, %d px off a lamp" % [gl.size(), total_off])
