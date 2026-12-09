extends RefCounted
## Stage 3 building art (lane s3view, game/art/recipes/industry.gd): every BUILD_ORDER_S3 kind has a
## building/<kind> + .shadow on the buildings.gd canvas/origin conventions, the turbine rotor anim, the night
## glow sprites, the LIGHTS / WIRE_ANCHOR / POLE_TOP / TURBINE_HUB / MINE_PILE consts, determinism, speed.

const Defs = preload("res://sim/defs.gd")
const Px = preload("res://game/art/px.gd")
const B = preload("res://game/art/recipes/buildings.gd")
const I = preload("res://game/art/recipes/industry.gd")
const ArtSet = preload("res://game/art/art_set.gd")

static func _build(seed: int = 1):
	var s = ArtSet.new()
	I.build(s, seed)
	load("res://game/art/recipes/civic.gd").build(s, seed)    # lane charter: building/town_hall
	return s

func test_s3view_every_kind_has_building_and_shadow(t) -> void:
	var s = _build()
	for kind: String in Defs.BUILD_ORDER_S3:
		var n := "building/" + kind
		var sz: Vector2i = Defs.BUILDINGS_S3[kind]["size"]
		t.check(s.has(n), "missing " + n)
		t.check(s.has(n + ".shadow"), "missing %s.shadow" % n)
		if not s.has(n):
			continue
		var im: Image = s.images[n]
		var o: Vector2i = s.origin(n)
		t.check(im.get_width() == sz.x * 32 + 2 * B.M, "%s width %d, want %d" % [n, im.get_width(), sz.x * 32 + 2 * B.M])
		t.check(o.x == B.M + sz.x * 16, "%s origin x %d, want %d" % [n, o.x, B.M + sz.x * 16])
		t.check(o.y == im.get_height() - 2, "%s origin y %d not on the last footprint row (h %d)" % [n, o.y, im.get_height()])
		t.check(o.y + 1 >= sz.y * 32, "%s canvas shorter than its footprint" % n)
		t.check(s.origin(n + ".shadow") == o, "%s.shadow origin differs" % n)
		var u := im.get_used_rect()
		t.check(u.size.x > sz.x * 16 and u.size.y > 20, "%s looks empty (used %s)" % [n, u])

func test_s3view_turbine_rotor_anim(t) -> void:
	var s = _build()
	t.check(s.anims.has("fx/turbine_rotor"), "fx/turbine_rotor is not an anim")
	if not s.anims.has("fx/turbine_rotor"):
		return
	var a: Dictionary = s.anims["fx/turbine_rotor"]
	t.check(a["frames"].size() >= 6 and a["frames"].size() <= 8, "rotor frames: %d" % a["frames"].size())
	t.check(a["loop"], "rotor anim does not loop")
	var o: Vector2i = s.origin("fx/turbine_rotor")
	var f0: Image = s.images[a["frames"][0]]
	t.check(f0.get_pixel(o.x, o.y).a > 0.5, "rotor origin is not on the hub")
	t.check(Px.digest(f0) != Px.digest(s.images[a["frames"][1]]), "rotor frames 0 and 1 are identical")
	# hub sits over the turbine's tower top, inside the turbine canvas
	var ti: Image = s.images["building/wind_turbine"]
	var hub: Vector2i = s.origin("building/wind_turbine") + I.TURBINE_HUB
	t.check(Rect2i(Vector2i.ZERO, ti.get_size()).has_point(hub), "TURBINE_HUB %s falls outside the turbine canvas" % hub)

func test_s3view_glow_sprites(t) -> void:
	var s = _build()
	for kind: String in ["smelter", "coal_generator"]:
		var n := "building/%s.glow" % kind
		t.check(s.has(n), "missing " + n)
		if not s.has(n):
			continue
		var g: Image = s.images[n]
		var b: Image = s.images["building/" + kind]
		t.check(g.get_size() == b.get_size(), "%s size %s != building %s" % [n, g.get_size(), b.get_size()])
		t.check(s.origin(n) == s.origin("building/" + kind), n + " origin differs from the building")
		var lit := 0
		var bad := 0
		var u := g.get_used_rect()
		for y in range(u.position.y, u.end.y):
			for x in range(u.position.x, u.end.x):
				var c := g.get_pixel(x, y)
				if c.a > 0.0:
					lit += 1
					if c.a < 0.999 or not c.is_equal_approx(b.get_pixel(x, y)):
						bad += 1
		t.check(lit >= 12, "%s has only %d lit pixels" % [n, lit])
		t.check(bad == 0, "%s: %d pixels not opaque or not matching the building" % [n, bad])
		t.check(lit < b.get_width() * b.get_height() / 6, "%s glows too much (%d px)" % [n, lit])

func test_s3view_consts_are_real_kinds_and_inside_sprites(t) -> void:
	var s = _build()
	for kind: String in I.LIGHTS:
		t.check(Defs.BUILDINGS_S3.has(kind), "LIGHTS kind %s is not a stage 3 kind" % kind)
		var l: Array = I.LIGHTS[kind]
		t.check(l.size() == 4 and l[3] is Vector2, "LIGHTS[%s] not in night_overlay LIT format" % kind)
		if Defs.BUILDINGS_S3.has(kind) and l.size() == 4:
			var sz: Vector2i = Defs.BUILDINGS_S3[kind]["size"]
			var p: Vector2 = l[3]
			t.check(p.x >= 0.0 and p.y >= 0.0 and p.x <= sz.x and p.y <= sz.y, "LIGHTS[%s] point %s off the footprint" % [kind, p])
			t.check(float(l[0]) > 0.5 and float(l[1]) > 0.0 and float(l[1]) <= 1.0, "LIGHTS[%s] radius/strength odd" % kind)
	var anchors: Dictionary = I.WIRE_ANCHOR.duplicate()
	anchors["power_pole#top"] = I.POLE_TOP
	for key: String in anchors:
		var kind := key.split("#")[0]
		t.check(Defs.BUILDINGS_S3.has(kind), "WIRE_ANCHOR kind %s is not a stage 3 kind" % kind)
		var n := "building/" + kind
		if not s.has(n):
			continue
		var im: Image = s.images[n]
		var p: Vector2i = s.origin(n) + anchors[key]
		t.check(im.get_used_rect().has_point(p), "%s anchor %s outside the sprite's used rect" % [key, anchors[key]])
		t.check(im.get_pixel(p.x, p.y).a > 0.5 or im.get_pixel(p.x, p.y + 1).a > 0.5, "%s anchor %s is not on a drawn pixel" % [key, anchors[key]])
	for k: String in ["power_pole", "coal_generator", "wind_turbine", "machine_shop"]:
		t.check(I.WIRE_ANCHOR.has(k), "WIRE_ANCHOR lacks " + k)
	t.check(I.WIRE_ANCHOR.get("power_pole", Vector2i.ZERO) == I.POLE_TOP, "WIRE_ANCHOR[power_pole] != POLE_TOP")

func test_s3view_ore_piles(t) -> void:
	var s = _build()
	for r: String in ["iron", "coal"]:
		var n := "fx/ore_pile/" + r
		t.check(s.has(n), "missing " + n)
		if s.has(n):
			var im: Image = s.images[n]
			var o: Vector2i = s.origin(n)
			t.check(im.get_used_rect().has_point(o) or im.get_pixel(o.x, o.y - 1).a > 0.5, n + " origin is not at the heap foot")
	var mi: Image = s.images["building/mine"]
	var foot: Vector2i = s.origin("building/mine") + I.MINE_PILE
	t.check(foot.x > 0 and foot.x < mi.get_width(), "MINE_PILE x off the mine canvas")

func test_s3view_deterministic_and_fast(t) -> void:
	var t0 := Time.get_ticks_usec()
	var a = _build()
	var ms := (Time.get_ticks_usec() - t0) / 1000.0
	var b = _build()
	var names: Array = a.images.keys()
	names.sort()
	var names_b: Array = b.images.keys()
	names_b.sort()
	t.check(names == names_b, "two builds made different sprite sets")
	var diff := 0
	for n: String in names:
		if b.images.has(n) and Px.digest(a.images[n]) != Px.digest(b.images[n]):
			diff += 1
	t.check(diff == 0, "%d sprites differ between two builds" % diff)
	print("    industry build %.0f ms, %d sprites" % [ms, names.size()])
	t.check(ms < 600.0, "industry recipe took %.0f ms" % ms)
