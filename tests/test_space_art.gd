extends RefCounted
## space-art: every space piece draws, the same way each time, inside its picture, standing on its ground point; what
## should shine at night has KEYED pixels; the parts that are laid over each other (pad, arms, fuel, rocket, fire) fit.

const Space = preload("res://game/art/space_art.gd")
const Px = preload("res://game/art/px.gd")
const LevelArt = preload("res://tests/test_levels_art.gd")
const TPX := 32
const LIT_MIN := 12
const LIT := ["pad", "pad.arms", "pad.start", "pad.launch", "rocket", "rocket.down", "flame.up", "flame.down", "lander",
	"lander.open", "lander.unload", "lander.flame", "landpad", "home.a", "home.b", "greenhouse", "drill.ice", "drill.ore", "store"]

func test_every_piece_draws_inside_its_picture(t) -> void:
	for n: String in Space.names():
		var im := Space.image(n)
		var u := im.get_used_rect()
		t.check(u.size.x > 8 and u.size.y > 8, "%s draws something (%s)" % [n, u])
		t.check(u.position.x > 0 and u.position.y > 0 and u.end.x < im.get_width() and u.end.y < im.get_height(),
			"%s is not cut off at the edge of its picture (%s in %s)" % [n, u, im.get_size()])
		var o := Space.origin(n)
		t.check(Rect2i(Vector2i.ZERO, im.get_size()).has_point(o), "%s: the ground point is in the picture" % n)
		var ts := Space.tiles(n)
		if ts.x > 0:
			t.check(absi(u.end.y - o.y) <= 8, "%s stands on its ground point (foot %d, point %d)" % [n, u.end.y, o.y])
			t.check(u.size.x <= ts.x * TPX + 44, "%s fits its %d tiles (%d px)" % [n, ts.x, u.size.x])

func test_the_same_name_gives_the_same_pixels(t) -> void:
	for n: String in Space.names():
		t.check(Px.digest(Space.make(n)) == Px.digest(Space.image(n)), "%s draws the same twice" % n)

func test_frames_really_move(t) -> void:
	for b: String in Space.PIECES:
		var seen := {}
		var list := Space.frames(b)
		for n: String in list:
			seen[Px.digest(Space.image(n))] = true
		t.check(seen.size() >= mini(list.size(), 3), "%s has %d frames, %d different" % [b, list.size(), seen.size()])

func test_what_shines_is_keyed(t) -> void:
	var lut := LevelArt.key_lut()
	for b: String in LIT:
		for n: String in Space.frames(b):
			var k := LevelArt.keyed_px(Space.image(n), lut)
			t.check(k >= LIT_MIN, "%s is lit at night (%d px)" % [n, k])
	for b in ["pad.b1", "pad.b2", "kit", "trail"]:
		var k := LevelArt.keyed_px(Space.image(Space.frames(b)[0]), lut)
		t.check(k < 200, "%s stays dark (%d px)" % [b, k])

func test_shadows_and_anchors(t) -> void:
	for b: String in Space.PIECES:
		var sh := Space.shadow(b)
		t.check(sh.is_empty() == (Space.tiles(b) == Vector2i.ZERO), "%s: buildings throw a shadow, effects do not" % b)
		if not sh.is_empty():
			var im: Image = sh["im"]
			var u := im.get_used_rect()
			t.check(u.end.y < im.get_height() and u.end.x < im.get_width(), "%s: the shadow is not cut (%s in %s)" % [b, u, im.get_size()])
		var r := Rect2i(-Space.origin(b), Space.image(Space.frames(b)[0]).get_size())
		for a: String in Space.anchors(b):
			t.check(r.has_point(Space.anchors(b)[a]), "%s: anchor %s is in the picture" % [b, a])

func test_overlays_share_the_pads_ground_point(t) -> void:
	for n in ["pad.arms", "pad.fuel0", "pad.b1", "pad.b2", "pad.b3"]:
		t.check(Space.image(n).get_size() == Space.image("pad").get_size() and Space.origin(n) == Space.origin("pad"), "%s lies on the pad" % n)
	var top: int = Space.origin("rocket").y - Space.image("rocket").get_used_rect().position.y
	t.check(top >= 190 and top <= 212, "the rocket is about six tiles tall (%d px)" % top)
	t.check(Space.image("suit.hero.w0").get_size() == Vector2i(48, 48), "people use the 48 px cell of all people")
