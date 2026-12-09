extends RefCounted
## Stage 3 view art (lane s3view): icons, ore deposit decals, fx and the industry draw helpers.
## Builds only game/art/recipes/industry_fx.gd into fresh ArtSets (fast, no full art build).

const Defs = preload("res://sim/defs.gd")
const Px = preload("res://game/art/px.gd")
const D = preload("res://game/art/industry_draw.gd")

const RES_ICONS := ["coal", "iron ore", "iron", "parts"]
const FX_ANIMS := ["fx/fire", "fx/fire_smoke", "fx/gen_smoke", "fx/smelter_sparks"]

static func _build_fx(seed: int = 1):
	var s = load("res://game/art/art_set.gd").new()
	load("res://game/art/recipes/industry_fx.gd").build(s, seed)
	load("res://game/art/recipes/civic.gd").build(s, seed)    # lane charter: icon/town_hall
	return s

func test_s3view_resource_and_kind_icons(t) -> void:
	var s = _build_fx()
	for r: String in RES_ICONS:
		t.check(Defs.RES_NAMES.has(r), "%s is a resource name" % r)
		var n := "icon/" + r
		t.check(s.has(n) and s.size(n) == Vector2i(16, 16), "%s exists and is 16x16" % n)
		t.check(s.has(n) and s.origin(n) == Vector2i(8, 8), "%s origin is the centre" % n)
	for k: String in Defs.BUILD_ORDER_S3:
		var n := "icon/" + k
		t.check(s.has(n) and s.size(n) == Vector2i(16, 16), "%s exists and is 16x16" % n)
	t.check(Defs.BUILD_ORDER_S3.size() == 9, "9 stage 3 kinds (lane charter: town_hall)")
	# the resource icons fill their 14x14 box (bold, readable at 32-48 screen px)
	for r: String in RES_ICONS:
		var u: Rect2i = s.images["icon/" + r].get_used_rect()
		t.check(u.size.x >= 10 and u.size.y >= 10, "icon/%s fills its box (%s)" % [r, u])

func test_s3view_deposits(t) -> void:
	var s = _build_fx()
	for kind in ["iron", "coal"]:
		for v in 4:
			var n := "deposit/%s/%d" % [kind, v]
			t.check(s.has(n) and s.size(n) == Vector2i(32, 32), "%s exists and is 32x32" % n)
			t.check(s.has(n) and s.origin(n) == Vector2i(16, 16), "%s origin = tile centre" % n)
			if s.has(n):
				var im: Image = s.images[n]
				var edge := 0.0
				for i in 32:
					edge = maxf(edge, maxf(maxf(im.get_pixel(i, 0).a, im.get_pixel(i, 31).a),
						maxf(im.get_pixel(0, i).a, im.get_pixel(31, i).a)))
				t.check(edge == 0.0, "%s leaves the tile edge clear" % n)
				t.check(im.get_used_rect().size.x >= 12, "%s is not empty" % n)
	t.check(not s.has("deposit/iron/4"), "only 4 variants")

func test_s3view_fx(t) -> void:
	var s = _build_fx()
	for a: String in FX_ANIMS:
		t.check(s.anims.has(a), "%s anim exists" % a)
		if s.anims.has(a):
			t.check(s.anims[a]["frames"].size() >= 4, "%s has >= 4 frames" % a)
	t.check(s.has("fx/wear") and s.size("fx/wear") == Vector2i(12, 12) and s.origin("fx/wear") == Vector2i(6, 6),
		"fx/wear is a 12x12 badge, origin centre")
	t.check(s.origin("fx/fire") == Vector2i(9, 25), "fx/fire origin = base centre")

func test_s3view_wire_points(t) -> void:
	var a := Vector2(10.5, 20.25)
	var b := Vector2(170.0, 44.0)
	for sag in [-1.0, 0.0, 5.0]:
		var p := D.wire_points(a, b, sag, 10)
		t.check(p.size() == 11, "11 points for 10 segments")
		t.check(p[0] == a and p[p.size() - 1] == b, "wire endpoints exact (sag %s)" % sag)
		var mid := p[5]
		var chord := a.lerp(b, 0.5)
		if sag != 0.0:
			t.check(mid.y > chord.y + 1.0, "wire middle sags below the chord (sag %s): %s vs %s" % [sag, mid, chord])
	var auto := D.wire_points(Vector2.ZERO, Vector2(1000, 0))[5]
	t.check(is_equal_approx(auto.y, 14.0), "auto sag capped at 14: %s" % auto.y)
	var short := D.wire_points(Vector2.ZERO, Vector2(10, 0))[5]
	t.check(is_equal_approx(short.y, 2.0), "auto sag at least 2: %s" % short.y)

func test_s3view_deposit_sprite(t) -> void:
	var s = _build_fx()
	t.check(D.deposit_sprite(Defs.Deposit.NONE, 3, 4) == "", "NONE -> empty name")
	t.check(D.deposit_sprite(99, 3, 4) == "" and D.deposit_sprite(-1, 3, 4) == "", "bad kind -> empty name")
	var seen := {}
	for kind in [Defs.Deposit.IRON, Defs.Deposit.COAL]:
		for y in 12:
			for x in 12:
				var n := D.deposit_sprite(kind, x, y)
				t.check(n == D.deposit_sprite(kind, x, y), "deterministic")
				if not s.has(n):
					t.check(false, "invalid deposit sprite name %s" % n)
				seen[n] = true
	t.check(seen.size() == 8, "all 8 deposit variants used over a 12x12 patch (%d)" % seen.size())

func test_s3view_deterministic_and_fast(t) -> void:
	var a = _build_fx(1)
	var b = _build_fx(1)
	t.check(a.images.size() == b.images.size(), "same sprite count")
	var bad := 0
	for n: String in a.images:
		if not b.images.has(n) or Px.digest(a.images[n]) != Px.digest(b.images[n]):
			bad += 1
	t.check(bad == 0, "industry_fx builds identically twice (%d differ)" % bad)
	var t0 := Time.get_ticks_usec()
	_build_fx(7)
	var ms := (Time.get_ticks_usec() - t0) / 1000.0
	print("  industry_fx build ms: %.1f" % ms)
	t.check(ms < 400.0, "industry_fx builds in reasonable time (%.1f ms)" % ms)
