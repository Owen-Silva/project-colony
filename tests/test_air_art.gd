extends RefCounted
## Lane navy-n7b: the warplane art (game/art/air_art.gd) and its shim (game/art/air_skins.gd). Every plane x facing
## bakes a non-empty body, family layer, ground shadow and night glow of the expected size; the bomber reads larger
## than the fighter and clearly smaller than the destroyer, and every plane fits the airport strip; nav lights sit on
## the drawing; unknown kinds, odd facings and odd eras fall back without a crash.

const AA = preload("res://game/art/air_art.gd")
const Skins = preload("res://game/art/air_skins.gd")
const SA = preload("res://game/art/ship_art.gd")
const VA = preload("res://game/art/vessel_art.gd")
const DT = preload("res://sim/transport/defs_transport.gd")

func test_every_plane_and_facing_bakes(t) -> void:
	for kind: String in AA.KINDS:
		var fs: Array = AA.facings(kind)
		t.check(fs.size() == 8, "%s: 8 facings (%d)" % [kind, fs.size()])
		for i in fs.size():
			var lk: Dictionary = fs[i]
			var im: Image = lk.img
			var fl: Image = lk.flag
			var gl: Image = lk.glow
			var sh: Image = lk.shadow
			var tag := "%s facing %d" % [kind, i]
			t.check(im.get_width() >= 12 and im.get_height() >= 10, tag + ": body at least 12 x 10 (%s)" % im.get_size())
			t.check(im.get_width() <= 64 and im.get_height() <= 64, tag + ": body at most 64 x 64 (%s)" % im.get_size())
			t.check(fl.get_size() == im.get_size() and gl.get_size() == im.get_size(), tag + ": flag and glow match body")
			t.check(not im.is_invisible() and not fl.is_invisible(), tag + ": plane and family colour drawn")
			t.check(not sh.is_invisible(), tag + ": a ground shadow")
			t.check(not gl.is_invisible(), tag + ": night nav lights")
			t.check(Rect2i(Vector2i.ZERO, im.get_size()).has_point(lk.org), tag + ": anchor inside the drawing")
			var hit: Rect2 = lk.hit
			t.check(hit.size.x > 6.0 and hit.size.y > 5.0, tag + ": a hover box")
			var lights: Array = lk.lights
			t.check(lights.size() >= 1, tag + ": a night light pool (%d)" % lights.size())
			for e: Array in lights:
				var at: Vector2 = Vector2(lk.org) + (e[0] as Vector2)
				t.check(Rect2(Vector2(-2, -2), Vector2(im.get_size()) + Vector2(4, 4)).has_point(at) and float(e[1]) > 0.3
					and float(e[2]) > 0.2, tag + ": light %s on the plane, radius and strength set" % [e])
		t.check((fs[0].img as Image).get_data() != (fs[4].img as Image).get_data(), kind + ": east and west drawn apart")
		t.check((fs[2].img as Image).get_data() != (fs[6].img as Image).get_data(), kind + ": south and north drawn apart")

func test_nav_lights_red_left_green_right(t) -> void:
	# Facing 6 = flying north (up the screen): the left wingtip (port, red) is on the screen's left, the right
	# (starboard, green) on its right.
	for kind: String in AA.KINDS:
		var gl: Image = AA.look(kind, 6).glow
		var red := Vector2.ZERO
		var nr := 0
		var green := Vector2.ZERO
		var ng := 0
		for y in gl.get_height():
			for x in gl.get_width():
				var c := gl.get_pixel(x, y)
				if c.a < 0.8:
					continue
				if c.r > 0.9 and c.g < 0.45 and c.b < 0.45:
					red += Vector2(x, y)
					nr += 1
				elif c.g > 0.9 and c.r < 0.6 and c.b < 0.8:
					green += Vector2(x, y)
					ng += 1
		t.check(nr > 0 and ng > 0, kind + ": a red and a green nav light (%d, %d px)" % [nr, ng])
		if nr > 0 and ng > 0:
			t.check(red.x / nr < green.x / ng, kind + ": red on the left wingtip, green on the right (flying north)")

func test_textures_and_skins(t) -> void:
	for kind: String in AA.KINDS:
		t.check(Skins.has_kind(kind) and Skins.kind_of(kind) == kind, kind + ": known to the shim")
		for i in 8:
			var sk: Dictionary = Skins.texture_for(kind, i, 3)
			var lk: Dictionary = AA.look(kind, i)
			for key: String in ["body", "flag", "glow", "shadow"]:
				var tx: Texture2D = sk.get(key)
				t.check(tx != null and tx.get_width() > 0 and tx.get_height() > 0, "%s %d: %s texture" % [kind, i, key])
			t.check((sk.body as Texture2D).get_size() == Vector2((lk.img as Image).get_size()), "%s %d: texture = image size" % [kind, i])
			t.check(sk.org == Vector2(lk.org) and sk.sh_org == Vector2(lk.sh_org), "%s %d: anchors" % [kind, i])
			t.check(Skins.look(kind, i) == sk, "%s %d: look() = texture_for()" % [kind, i])
			var wr: Dictionary = Skins.wreck(kind, i)
			t.check(wr.get("tex") != null and (wr.tex as Texture2D).get_size() == (sk.body as Texture2D).get_size(),
				"%s %d: a wreck the body's size" % [kind, i])
		t.check(Skins.texture_for(kind, 0) == Skins.texture_for(kind, 0), kind + ": textures cached, not rebuilt")
		t.check(Skins.wreck(kind, 2) == Skins.wreck(kind, 2), kind + ": wrecks cached")
	t.check(Skins.facing_of(Vector2(0, 1)) == 2 and Skins.facing_of(Vector2(-1, -1)) == 5, "facing_of: south 2, north-west 5")
	t.check(Skins.facing_of(Vector2(1, 0.3), 0) == 0, "facing_of keeps east for a small wobble (hysteresis)")

func test_fallbacks_never_crash(t) -> void:
	for bad in ["", "jet", "Fighter", null, 7, 3.5, &"zeppelin", [], {}]:
		t.check(not Skins.has_kind(bad), "%s: not a known plane" % [bad])
		t.check(Skins.kind_of(bad) == AA.FALLBACK, "%s: falls back to %s" % [bad, AA.FALLBACK])
		var sk: Dictionary = Skins.texture_for(bad, 3, 2)
		t.check(sk.get("body") != null and sk.body == Skins.texture_for(AA.FALLBACK, 3).body, "%s: fallback textures" % [bad])
		t.check(Skins.night_lights(bad, 3).size() >= 1 and Skins.hit_of(bad, 3).size.x > 0.0, "%s: fallback lights and hit" % [bad])
		t.check(Skins.wreck(bad, 3).get("tex") != null, "%s: fallback wreck" % [bad])
	t.check(Skins.has_kind(&"bomber") and Skins.kind_of(&"bomber") == "bomber", "a StringName id works")
	t.check(Skins.texture_for("bomber", -1) == Skins.texture_for("bomber", 7), "facing -1 wraps to 7")
	t.check(Skins.texture_for("bomber", 9) == Skins.texture_for("bomber", 1), "facing 9 wraps to 1")
	t.check(Skins.night_lights("bomber", -3) == Skins.night_lights("bomber", 5), "night lights wrap too")
	for era in [-3, 0, 1, 2, 3, 99]:
		t.check(Skins.texture_for("air_transport", 2, era) == Skins.texture_for("air_transport", 2), "era %d: the same art" % era)
	t.check(AA.look("nonsense", 12) == AA.look(AA.FALLBACK, 4), "air_art: unknown kind and facing 12 fall back too")
	t.check(not Skins.has_kind("destroyer"), "a warship is not a plane")

func test_scale(t) -> void:
	var fi: Rect2 = AA.hit_of("fighter", 1)
	var sc: Rect2 = AA.hit_of("scout_plane", 1)
	var bo: Rect2 = AA.hit_of("bomber", 1)
	var tr: Rect2 = AA.hit_of("air_transport", 1)
	var dd: Rect2 = SA.hit_of("destroyer", 0)
	var area := func(r: Rect2) -> float: return r.size.x * r.size.y
	t.check(area.call(bo) > area.call(fi) * 1.8, "bomber (%s) clearly bigger than the fighter (%s)" % [bo.size, fi.size])
	t.check(area.call(sc) <= area.call(fi) * 1.15, "scout (%s) no bigger than the fighter (%s)" % [sc.size, fi.size])
	t.check(area.call(tr) > area.call(fi) * 1.5, "transport (%s) bigger than the fighter" % [tr.size])
	for k: String in AA.KINDS:
		for i in 8:
			var h: Rect2 = AA.hit_of(k, i)
			t.check(maxf(h.size.x, h.size.y) < dd.size.x * 0.75, "%s %d (%s) clearly smaller than the destroyer (%.0f long)" % [k, i, h.size, dd.size.x])
			t.check(h.size.x < 3.0 * 32.0 - 8.0, "%s %d fits the 3-tile airport strip (%.0f px wide)" % [k, i, h.size.x])
	var civ: Rect2 = VA.hit_of(DT.V_CARGO_PLANE, 1)
	t.check(area.call(fi) < area.call(civ) * 1.5, "fighter (%s) near or under the civil cargo plane (%s)" % [fi.size, civ.size])

func test_bake_report(t) -> void:
	t.check(Skins.bake_images() >= 0.0 and AA._looks.size() == AA.KINDS.size(), "bake_images bakes every plane (CPU side)")
	t.check(Skins.bake_images() < 5.0, "bake_images is a no-op once baked")
	var rep: Dictionary = Skins.prebake()
	t.check(float(rep.ms) >= 0.0 and (rep.per as Dictionary).size() == AA.KINDS.size(), "bake report per plane")
	t.check(int(rep.bytes) > 0 and int(rep.bytes) < 4 * 1024 * 1024, "texture memory under 4 MB (%d bytes)" % int(rep.bytes))
	print("AIRART bake ms total=%.1f per=%s bytes=%d" % [float(rep.ms), rep.per, int(rep.bytes)])
