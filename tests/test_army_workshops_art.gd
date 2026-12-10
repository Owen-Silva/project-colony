extends RefCounted
## v0.2.1 workshop sprites + public/private flag API (lane v021-art-L15 workshops; game/art/recipes/industry.gd,
## build_workshops / FLAG_POLE / FLAG_HOIST / standard() / family_banner()). Auto-discovered by tests/run_tests.gd.
## Writes nothing to disk.

const IA = preload("res://game/art/recipes/industry.gd")
const B = preload("res://game/art/recipes/buildings.gd")
const ArtSet = preload("res://game/art/art_set.gd")
const SEED := 20261205   # game/art/art.gd ART_SEED

static var _set = null

static func _built():
	if _set == null:
		_set = ArtSet.new()
		IA.build_workshops(_set, SEED)
	return _set

static func _opaque(im: Image) -> int:
	var n := 0
	for y in im.get_height():
		for x in im.get_width():
			if im.get_pixel(x, y).a > 0.5:
				n += 1
	return n

## Pixels opaque in exactly one of two same-size images.
static func _xor(a: Image, b: Image) -> int:
	var n := 0
	for y in a.get_height():
		for x in a.get_width():
			if (a.get_pixel(x, y).a > 0.5) != (b.get_pixel(x, y).a > 0.5):
				n += 1
	return n

func test_workshops_sizes_origins_poles(t) -> void:
	var s = _built()
	t.check(IA.WORKSHOP_SPEC.size() == 9, "9 workshop kinds")
	for kind: String in IA.WORKSHOP_SPEC:
		var sp: Array = IA.WORKSHOP_SPEC[kind]
		var name := "building/" + kind
		t.check(s.images.has(name) and s.images.has(name + ".shadow"), "%s + .shadow registered" % name)
		if not s.images.has(name):
			continue
		var im: Image = s.images[name]
		var want: Vector2i = B._canvas(sp[0], sp[1], sp[2]).get_size()
		t.check(im.get_size() == want, "%s size %s == canvas %s" % [name, im.get_size(), want])
		var o: Vector2i = B._origin(sp[0], sp[1], sp[2])
		t.check(s.origins[name] == o, "%s origin %s == %s" % [name, s.origins[name], o])
		t.check(s.origins[name + ".shadow"] == o, "%s.shadow origin" % name)
		t.check(_opaque(im) > 1500, "%s has opaque pixels (%d)" % [name, _opaque(im)])
		t.check(IA.FLAG_POLE.has(kind), "%s has a FLAG_POLE" % kind)
		if not IA.FLAG_POLE.has(kind):
			continue
		var p: Vector2i = o + IA.FLAG_POLE[kind]
		var inside := p.x >= 1 and p.y >= 3 and p.x < im.get_width() and p.y < im.get_height()
		t.check(inside, "%s pole top %s inside the canvas (knob room above)" % [kind, p])
		if inside:
			t.check(im.get_pixelv(p).a > 0.5, "%s pole top %s opaque" % [kind, p])
			t.check(im.get_pixelv(p + Vector2i(0, -1)).a > 0.5, "%s brass knob above the pole top" % kind)
		# the flag rectangle drawn at origin + FLAG_POLE - FLAG_HOIST must fit the canvas width (the view may draw
		# above the canvas top, but never past its sides)
		var fx: int = p.x - IA.FLAG_HOIST.x
		t.check(fx >= 0 and fx + IA.FLAG_SIZE.x <= im.get_width(), "%s flag fits the canvas width" % kind)
		# pole is not at the front-left corner (where the family pennant of citizens_art is planted)
		t.check(IA.FLAG_POLE[kind].y < -sp[1] * 16, "%s pole stands in the back half" % kind)
	t.check(IA.FLAG_POLE.size() == IA.WORKSHOP_SPEC.size(), "FLAG_POLE covers exactly the workshop kinds")

func test_workshops_glow(t) -> void:
	var s = _built()
	for kind: String in IA.WORKSHOP_SPEC:
		var name := "building/%s.glow" % kind
		var want: bool = IA.WORKSHOP_GLOW.has(kind)
		t.check(s.images.has(name) == want, "%s %s" % [name, "registered" if want else "absent"])
		if want and s.images.has(name):
			var g: Image = s.images[name]
			t.check(g.get_size() == s.images["building/" + kind].get_size(), "%s same size as the sprite" % name)
			t.check(s.origins[name] == s.origins["building/" + kind], "%s same origin" % name)
			var n := _opaque(g)
			t.check(n >= 20 and n < 1500, "%s has a few emissive pixels (%d)" % [name, n])

func test_workshops_silhouettes_differ(t) -> void:
	# Same-canvas pairs must not read as the same building: >= 600 px of their alpha masks differ (about 5% of a
	# 2x2 canvas; the drawn shapes differ by far more, this guards against two recipes collapsing into one).
	var s = _built()
	var kinds: Array = IA.WORKSHOP_SPEC.keys()
	for i in kinds.size():
		for j in range(i + 1, kinds.size()):
			var a: Image = s.images["building/" + kinds[i]]
			var b: Image = s.images["building/" + kinds[j]]
			if a.get_size() != b.get_size():
				continue
			var d := _xor(a, b)
			t.check(d >= 600, "%s vs %s silhouettes differ by %d px" % [kinds[i], kinds[j], d])

func test_flags_shapes(t) -> void:
	var std: Image = IA.standard()
	t.check(std.get_size() == IA.FLAG_SIZE, "standard size %s" % [std.get_size()])
	t.check(IA.standard() == std, "standard() cached")
	t.check(std.get_pixelv(IA.FLAG_HOIST + Vector2i(1, 0)).a > 0.5, "standard opaque right beside the hoist")
	t.check(std.get_pixel(1, 5).is_equal_approx(P_BRASS(1)), "standard hoist edge is brass")
	for y in std.get_height():
		t.check(std.get_pixel(0, y).a == 0.0, "standard column 0 transparent (row %d)" % y)
	var w_std := 0
	for y in std.get_height():
		for x in std.get_width():
			if std.get_pixel(x, y).a > 0.5:
				w_std += 1
	t.check(w_std >= 120 and w_std <= std.get_width() * std.get_height(), "standard %d opaque px" % w_std)
	for crest in [1, 2, 3, 4, 5, 6, 7, 8]:
		for number in [1, 3, 12, 99]:
			var fam: Image = IA.family_banner(crest, number)
			t.check(fam.get_size() == std.get_size(), "family_banner(%d, %d) same size as standard" % [crest, number])
			t.check(IA.family_banner(crest, number) == fam, "family_banner(%d, %d) cached" % [crest, number])
			t.check(fam.get_pixel(0, 1).a == 0.0, "family_banner column 0 transparent")
			t.check(fam.get_pixelv(IA.FLAG_HOIST + Vector2i(1, 0)).a > 0.5, "family cloth right beside the hoist")
			# Shape test for colour-blind reading at 1x: >= 6 px of the masks differ. 6 px is the smallest
			# difference a 1x player could still read as a different outline (one 2x3 nick, the size of the
			# pennant's own notch); the real gap (crossbar + fringe + 2 wider columns vs the notch) is ~60 px.
			var d := _xor(std, fam)
			t.check(d >= 6, "standard vs family_banner(%d, %d) masks differ by %d px (>= 6)" % [crest, number, d])

func test_family_banner_matches_citizens_banner(t) -> void:
	var ca = load("res://game/art/citizens_art.gd")
	for n in [1, 2, 3, 5, 7, 12, 47, 99]:
		var ban: Image = ca.banner(n).get_image()
		var fam: Image = IA.family_banner(n, n)
		# banner(n)'s pennant (cloth x 3..12, y 3..12) + its outline = region x 3..13, y 2..13; family_banner draws
		# it shifted by (-2, -2): region x 1..11, y 0..11.
		var a := ban.get_region(Rect2i(3, 2, 11, 12))
		var b := fam.get_region(Rect2i(1, 0, 11, 12))
		var diff := 0
		for y in a.get_height():
			for x in a.get_width():
				if not a.get_pixel(x, y).is_equal_approx(b.get_pixel(x, y)):
					diff += 1
		t.check(diff == 0, "family_banner(%d, %d) cloth == citizens_art.banner(%d) pennant (%d px differ)" % [n, n, n, diff])

func test_workshops_leave_stage3_alone(t) -> void:
	# build() registers none of the new names (they come only from build_workshops).
	var s = ArtSet.new()
	IA.build(s, SEED)
	for kind: String in IA.WORKSHOP_SPEC:
		t.check(not s.images.has("building/" + kind), "build() does not register building/%s" % kind)

static func P_BRASS(i: int) -> Color:
	return preload("res://game/art/palette.gd").BRASS[i]
