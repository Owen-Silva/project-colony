extends RefCounted
## v0.2.1 jobs + housing art tests (lane v021-art-jobs: J3b school / university / clinic, H2 housing marks;
## auto-discovered by tests/run_tests.gd). Writes nothing to disk.

const P = preload("res://game/art/palette.gd")
const Px = preload("res://game/art/px.gd")
const CJ = preload("res://game/art/recipes/civic_jobs.gd")
const HM = preload("res://game/art/recipes/housing_marks.gd")
const Icons = preload("res://game/art/recipes/icons.gd")   # dock and harbour are drawn there, not in civic_jobs
const ArtSet = preload("res://game/art/art_set.gd")

const SEED := 20261205   # game/art/art.gd ART_SEED
const SIZES := {"school": Vector2i(72, 98), "university": Vector2i(104, 153), "clinic": Vector2i(72, 98)}
## Smallest allowed silhouette difference (alpha > 0.5 masks, XOR pixel count) between the two 2x2 buildings.
## 120 px is about an 11x11 block: a bell-cote or a cross gable, a shape told apart at a glance at 1x.
const MIN_SILHOUETTE_DIFF := 120
## The signature colour of each building that the flag must never cover.
const SIGNATURE := {"school": "BRASS2", "university": "TEAL", "clinic": "GREEN"}

static var _set = null

static func _art():
	if _set == null:
		var t0 := Time.get_ticks_msec()
		_set = ArtSet.new()
		CJ.build(_set, SEED)
		Icons.build(_set, SEED)
		print("    art jobs: 3 buildings + icons built in %d ms" % (Time.get_ticks_msec() - t0))
	return _set

static func _same(a: Color, b: Color) -> bool:
	return a.a > 0.5 and (a.to_rgba32() | 0xff) == (b.to_rgba32() | 0xff)

static func _count(im: Image, r: Rect2i, cols: Array) -> int:
	var n := 0
	var rr := r.intersection(Rect2i(Vector2i.ZERO, im.get_size()))
	for y in range(rr.position.y, rr.end.y):
		for x in range(rr.position.x, rr.end.x):
			var c := im.get_pixel(x, y)
			for k: Color in cols:
				if _same(c, k):
					n += 1
					break
	return n

static func _opaque(im: Image) -> int:
	var n := 0
	for y in im.get_height():
		for x in im.get_width():
			if im.get_pixel(x, y).a > 0.5:
				n += 1
	return n

static func _sig_cols(tag: String) -> Array:
	match tag:
		"BRASS2":
			return [P.BRASS[2], P.BRASS_GS[2]]   # look-lk2b: lit sprites wear the night-safe twin
		"TEAL":
			return [P.CLOTH_TEAL[1], P.CLOTH_TEAL[2], P.CLOTH_TEAL[3]]
		"GREEN":
			return [P.STAMINA[1], P.STAMINA[2], P.STAMINA[3]]
	return []

## The stages this file draws: "" = stage 0 (era 0), ".t" = stage 1 (era 1). ".m" (stage 2) is modern_civ.gd.
const STAGES := ["", ".t"]

func test_art_jobs_sprites_sizes_origins(t) -> void:
	var s = _art()
	for k: String in CJ.KINDS:
		t.check(s.images.has("icon/" + k), "icon/" + k + " built")
		for sfx: String in STAGES:
			var name := "building/" + k + sfx
			t.check(s.images.has(name), name + " built")
			t.check(s.images.has(name + ".shadow"), name + ".shadow built")
			if not s.images.has(name):
				continue
			var im: Image = s.images[name]
			t.check(im.get_size() == SIZES[k] and im.get_format() == Image.FORMAT_RGBA8,
				"%s is %dx%d RGBA8 (got %dx%d)" % [name, SIZES[k].x, SIZES[k].y, im.get_width(), im.get_height()])
			t.check(s.origins[name] == CJ.origin(k), "%s origin %s" % [name, CJ.origin(k)])
			t.check(_opaque(im) > im.get_width() * im.get_height() / 3, name + " is mostly solid")
			var foot: Vector2i = s.origins[name]
			t.check(im.get_pixel(foot.x, foot.y - 3).a > 0.5, name + " stands on its origin (front-centre solid)")
		if s.images.has("building/" + k) and s.images.has("building/" + k + ".t"):
			t.check(Px.digest(s.images["building/" + k]) != Px.digest(s.images["building/" + k + ".t"]),
				k + ": stage 0 and stage 1 are different drawings")
		var ic: Image = s.images["icon/" + k]
		t.check(ic.get_size() == Vector2i(16, 16), "icon/%s is 16x16" % k)
		t.check(_opaque(ic) > 60, "icon/%s has a body" % k)
	t.check(Px.digest(s.images["icon/school"]) != Px.digest(s.images["icon/clinic"]), "school and clinic icons differ")

## Lane nits-1224 (look-1223 #27): Dock and Harbour had no icon of their own (the scaled-down building: a grey squiggle).
func test_art_dock_harbour_icons(t) -> void:
	var s = ArtSet.new()
	Icons.build(s, SEED)
	for k: String in ["dock", "harbour"]:
		t.check(s.images.has("icon/" + k), "icon/%s is drawn" % k)
		if not s.images.has("icon/" + k):
			return
		var ic: Image = s.images["icon/" + k]
		t.check(ic.get_size() == Vector2i(16, 16) and _opaque(ic) > 120, "icon/%s fills its 16x16 (%d px)" % [k, _opaque(ic)])
	t.check(Px.digest(s.images["icon/dock"]) != Px.digest(s.images["icon/harbour"]), "dock and harbour icons differ")

func test_art_jobs_windows_glow(t) -> void:
	var s = _art()
	for k: String in CJ.KINDS:
		for sfx: String in STAGES:
			var name := "building/" + k + sfx
			t.check(s.windows.has(name), name + " registers a night window band")
			var r: Rect2i = s.windows.get(name, Rect2i())
			t.check(r.size.x > 8 and r.size.y > 4, "%s window band is a real area (%s)" % [name, r])

func test_art_jobs_flag_pole_anchor_clear(t) -> void:
	var s = _art()
	for k: String in CJ.KINDS:
		for sfx: String in STAGES:
			var name := "building/" + k + sfx
			var im: Image = s.images[name]
			var tp: Vector2i = s.origins[name] + CJ.FLAG_POLE[k]
			t.check(_same(im.get_pixel(tp.x, tp.y), P.WOOD[1]), "%s pole top (%d,%d) is the right wood column" % [name, tp.x, tp.y])
			t.check(_same(im.get_pixel(tp.x - 1, tp.y + 4), P.WOOD[3]), "%s pole left column is lit wood" % name)
			t.check(_same(im.get_pixel(tp.x, tp.y - 2), P.BRASS[3]), "%s pole carries its brass cap" % name)
			var top_left := tp - CJ.FLAG_HOIST
			var fr := Rect2i(top_left.x + 1, top_left.y, CJ.FLAG_SIZE.x - 1, CJ.FLAG_SIZE.y)
			t.check(Rect2i(Vector2i(-40, -40), im.get_size() + Vector2i(80, 80)).encloses(fr), "%s flag rect near the sprite" % name)
			var hit := _count(im, fr, _sig_cols(SIGNATURE[k]))
			t.check(hit == 0, "%s flag rect %s keeps the signature clear (%d px under it)" % [name, fr, hit])

func test_art_jobs_silhouettes_distinct(t) -> void:
	var s = _art()
	for sfx: String in STAGES:
		var a: Image = s.images["building/school" + sfx]
		var b: Image = s.images["building/clinic" + sfx]
		var diff := 0
		for y in a.get_height():
			for x in a.get_width():
				if (a.get_pixel(x, y).a > 0.5) != (b.get_pixel(x, y).a > 0.5):
					diff += 1
		print("    closest silhouettes school/clinic%s differ by %d px" % [sfx, diff])
		t.check(diff >= MIN_SILHOUETTE_DIFF, "school%s vs clinic%s silhouettes differ by >= %d px (got %d)" % [sfx, sfx, MIN_SILHOUETTE_DIFF, diff])

func test_art_jobs_clinic_green_cross_not_red(t) -> void:
	var s = _art()
	for sfx: String in STAGES:
		var im: Image = s.images["building/clinic" + sfx]
		var cross := Rect2i(28, 34, 17, 17)
		var green := _count(im, cross, [P.STAMINA[1], P.STAMINA[2], P.STAMINA[3]])
		var red := _count(im, cross, [P.CLOTH_RED[1], P.CLOTH_RED[2], P.CLOTH_RED[3], P.ROOF[1], P.ROOF[2], P.ROOF[3]])
		t.check(green >= 40, "clinic%s shows a big green cross (%d green px)" % [sfx, green])
		t.check(red == 0, "clinic%s cross area has no red at all (%d red px)" % [sfx, red])
		var white := _count(im, cross, [P.WHITE])
		t.check(white >= 20, "clinic%s: the green cross sits on a white roundel (%d px)" % [sfx, white])

func test_art_jobs_signature_colours(t) -> void:
	var s = _art()
	var teal: Array = [P.CLOTH_TEAL[1], P.CLOTH_TEAL[2], P.CLOTH_TEAL[3]]
	for sfx: String in STAGES:
		var sch_any: Image = s.images["building/school" + sfx]
		t.check(_count(sch_any, Rect2i(30, 14, 12, 12), [P.BRASS[2], P.BRASS[3], P.BRASS_GS[2]]) >= 12, "school%s bell is brass in the cote" % sfx)
		var uni_any: Image = s.images["building/university" + sfx]
		t.check(_count(uni_any, Rect2i(20, 98, 64, 34), [P.CLOTH_RED[1], P.CLOTH_RED[2]]) >= 80, "university%s flies crimson banners" % sfx)
	# stage 1 (".t"): the red clapboard school, the teal dome, the SAND walls
	var sch: Image = s.images["building/school.t"]
	var red := _count(sch, Rect2i(11, 59, 50, 30), [P.ROOF[1], P.ROOF[2], P.ROOF[3]])
	t.check(red >= 200, "school.t walls are red clapboard (%d red px)" % red)
	var uni: Image = s.images["building/university.t"]
	t.check(_count(uni, Rect2i(36, 40, 32, 18), teal) >= 150, "university.t dome is teal")
	var sand := _count(uni, Rect2i(8, 100, 88, 46), [P.SAND[0], P.SAND[1], P.SAND[2], P.SAND[3], P.SAND_GS[3]])
	print("    school.t red clapboard %d px, university.t sandstone %d px" % [red, sand])
	t.check(sand >= 600, "university.t walls are sandstone (%d sand px)" % sand)
	# stage 0 (era 0): limewash and oak, rubble sandstone and no dome, thatch
	var sch0: Image = s.images["building/school"]
	var lime := _count(sch0, Rect2i(11, 34, 50, 55), [P.LIMEWASH[1], P.LIMEWASH[2], P.LIMEWASH[3]])
	var red0 := _count(sch0, Rect2i(11, 59, 50, 30), [P.ROOF[1], P.ROOF[2], P.ROOF[3]])
	t.check(lime >= 300 and red0 < 20, "era-0 school is limewash in oak, not clapboard (%d limewash, %d red px)" % [lime, red0])
	var uni0: Image = s.images["building/university"]
	var stone0 := _count(uni0, Rect2i(8, 100, 88, 46), [P.SANDSTONE[1], P.SANDSTONE[2], P.SANDSTONE[3], P.SANDSTONE[4],
		P.SANDSTONE_GS[3], P.SANDSTONE_GS[4]])
	var teal0 := _count(uni0, Rect2i(Vector2i.ZERO, uni0.get_size()), teal)
	t.check(stone0 >= 600 and teal0 == 0, "era-0 university is rubble sandstone with no dome (%d stone, %d teal px)" % [stone0, teal0])
	var cli0: Image = s.images["building/clinic"]
	var thatch := _count(cli0, Rect2i(2, 12, 68, 54), [P.THATCH[1], P.THATCH[2], P.THATCH[3], P.THATCH[4],
		P.THATCH_GS[1], P.THATCH_GS[2], P.THATCH_GS[4]])
	t.check(thatch >= 400, "era-0 clinic is thatched (%d thatch px)" % thatch)
	print("    era 0: school limewash %d px, university stone %d px, clinic thatch %d px" % [lime, stone0, thatch])

func test_art_jobs_deterministic(t) -> void:
	for k: String in CJ.KINDS:
		for stage in 2:
			t.check(Px.digest(CJ.draw(k, SEED, stage)) == Px.digest(CJ.draw(k, SEED, stage)), "%s stage %d draws the same twice" % [k, stage])
	t.check(CJ.draw("nope", SEED).get_size() == Vector2i(1, 1), "unknown kind -> 1x1")

func test_art_jobs_housing_signs(t) -> void:
	var dark: Array = [P.CLOTH_RED[0], P.CLOTH_RED[1], P.CLOTH_RED[2], P.CLOTH_RED[3]]
	var light: Array = [P.SAND[0], P.SAND[1], P.SAND[2], P.SAND[3]]
	var sale: Image = HM.sale_sign(dark, 7)
	var rent: Image = HM.rent_sign(dark, 12)
	t.check(sale.get_size() == HM.SALE_SIZE and sale.get_format() == Image.FORMAT_RGBA8, "sale sign %s" % HM.SALE_SIZE)
	t.check(rent.get_size() == HM.RENT_SIZE and rent.get_format() == Image.FORMAT_RGBA8, "rent sign %s" % HM.RENT_SIZE)
	t.check(sale.get_pixel(HM.SALE_ORIGIN.x, HM.SALE_ORIGIN.y).a > 0.5, "sale sign origin is the post foot")
	t.check(rent.get_pixel(HM.RENT_ORIGIN.x, HM.RENT_ORIGIN.y).a > 0.5, "rent sign origin is the post foot")
	var full := Rect2i(0, 0, 64, 64)
	t.check(_count(sale, full, [dark[2]]) >= 20, "sale board takes the crest colour")
	t.check(_count(rent, full, [dark[2]]) >= 20, "rent board takes the crest colour")
	t.check(_count(sale, full, [P.WHITE]) >= 7, "dark crest -> pale number")
	t.check(_count(HM.sale_sign(light, 7), full, [P.WHITE]) == 0, "light crest -> dark number")
	t.check(_count(sale, Rect2i(2, 1, 11, 11), [P.BRASS[2], P.BRASS[3]]) >= 50, "sale sign wears a big brass coin on top")
	t.check(_count(rent, Rect2i(17, 6, 5, 15), [P.BRASS[2], P.BRASS[3]]) >= 20, "rent sign hangs a brass key")
	t.check(Px.digest(HM.sale_sign(dark, 7)) != Px.digest(HM.sale_sign(dark, 8)), "the number shows on the sign")
	t.check(Px.digest(HM.rent_sign(dark, 3)) != Px.digest(HM.rent_sign(light, 3)), "the crest colour shows on the sign")
	# silhouettes, feet aligned: the coin-topped post and the gallows must not read alike
	var diff := 0
	for y in range(-30, 4):
		for x in range(-12, 24):
			var ps := HM.SALE_ORIGIN + Vector2i(x, y)
			var pr := HM.RENT_ORIGIN + Vector2i(x, y)
			var a := Rect2i(Vector2i.ZERO, sale.get_size()).has_point(ps) and sale.get_pixel(ps.x, ps.y).a > 0.5
			var b := Rect2i(Vector2i.ZERO, rent.get_size()).has_point(pr) and rent.get_pixel(pr.x, pr.y).a > 0.5
			if a != b:
				diff += 1
	print("    sale/rent sign silhouettes differ by %d px" % diff)
	t.check(diff >= 120, "sale vs rent silhouettes differ by >= 120 px (got %d)" % diff)
	var pub: Image = HM.sale_sign(HM.PUBLIC_RAMP, 0)
	t.check(_count(pub, Rect2i(1, 13, 13, 9), [P.BRASS[3]]) >= 12, "public board shows the brass hall")
	t.check(_count(pub, full, [P.WHITE]) == 0, "public board has no family number")
	t.check(HM.rent_sign(dark, 123).get_size() == HM.RENT_SIZE, "3-digit numbers fit (rent shows the last two)")

func test_art_jobs_door_crest(t) -> void:
	var blue: Array = [P.ICE[0], P.ICE[1], P.ICE[2], P.ICE[3]]
	var c: Image = HM.door_crest(blue)
	t.check(c.get_size() == HM.CREST_SIZE and c.get_format() == Image.FORMAT_RGBA8, "door crest %s" % HM.CREST_SIZE)
	t.check(_count(c, Rect2i(0, 0, 9, 10), [blue[2]]) >= 10, "crest takes the tenant's colour")
	t.check(_count(c, Rect2i(0, 0, 9, 10), [P.BRASS[2], P.BRASS[3]]) >= 14, "crest has a brass rim")
	t.check(c.get_pixel(HM.CREST_ORIGIN.x, HM.CREST_ORIGIN.y + 1).a > 0.5, "crest origin is its top-centre")
	t.check(Px.digest(c) != Px.digest(HM.door_crest([P.CLOTH_RED[0], P.CLOTH_RED[1], P.CLOTH_RED[2], P.CLOTH_RED[3]])),
		"crests of different families differ")
