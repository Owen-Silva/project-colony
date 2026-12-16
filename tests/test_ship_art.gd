extends RefCounted
## Lane navy-art (N7a): the warship art (game/art/ship_art.gd) and its shim (game/art/ship_skins.gd). Every hull x
## facing bakes a non-empty body, family layer, wake and night glow of the expected size; the destroyer reads
## larger than the cargo ship and the patrol boat sits near the barge; night lights exist and sit on the drawing;
## unknown kinds, odd facings and odd eras fall back without a crash.

const SA = preload("res://game/art/ship_art.gd")
const Skins = preload("res://game/art/ship_skins.gd")
const VA = preload("res://game/art/vessel_art.gd")
const DT = preload("res://sim/transport/defs_transport.gd")

func test_every_hull_and_facing_bakes(t) -> void:
	for kind: String in SA.KINDS:
		var fs: Array = SA.facings(kind)
		t.check(fs.size() == 8, "%s: 8 facings (%d)" % [kind, fs.size()])
		for i in fs.size():
			var lk: Dictionary = fs[i]
			var im: Image = lk.img
			var fl: Image = lk.flag
			var gl: Image = lk.glow
			var sh: Image = lk.shadow
			var tag := "%s facing %d" % [kind, i]
			t.check(im.get_width() >= 16 and im.get_height() >= 12, tag + ": body at least 16 x 12 (%s)" % im.get_size())
			t.check(fl.get_size() == im.get_size() and gl.get_size() == im.get_size(), tag + ": flag and glow match body")
			t.check(not im.is_invisible() and not fl.is_invisible(), tag + ": hull and family colour drawn")
			t.check(not sh.is_invisible(), tag + ": a wake")
			t.check(not gl.is_invisible(), tag + ": a night glow")
			t.check(Rect2i(Vector2i.ZERO, im.get_size()).has_point(lk.org), tag + ": anchor inside the drawing")
			var hit: Rect2 = lk.hit
			t.check(hit.size.x > 8.0 and hit.size.y > 6.0, tag + ": a hover box")
			var lights: Array = lk.lights
			t.check(lights.size() >= 2, tag + ": bridge and mast lights (%d)" % lights.size())
			for e: Array in lights:
				var at: Vector2 = Vector2(lk.org) + (e[0] as Vector2)
				t.check(Rect2(Vector2.ZERO, Vector2(im.get_size())).has_point(at) and float(e[1]) > 0.5 and float(e[2]) > 0.3,
					tag + ": light %s inside, radius and strength set" % [e])
		t.check((fs[0].img as Image).get_data() != (fs[4].img as Image).get_data(), kind + ": east and west drawn apart")
		t.check((fs[2].img as Image).get_data() != (fs[6].img as Image).get_data(), kind + ": south and north drawn apart")

func test_textures_and_skins(t) -> void:
	for kind: String in SA.KINDS:
		t.check(Skins.has_kind(kind) and Skins.kind_of(kind) == kind, kind + ": known to the shim")
		for i in 8:
			var sk: Dictionary = Skins.texture_for(kind, i, 2)
			var lk: Dictionary = SA.look(kind, i)
			for key: String in ["body", "flag", "glow", "shadow"]:
				var tx: Texture2D = sk.get(key)
				t.check(tx != null and tx.get_width() > 0 and tx.get_height() > 0, "%s %d: %s texture" % [kind, i, key])
			t.check((sk.body as Texture2D).get_size() == Vector2((lk.img as Image).get_size()), "%s %d: texture = image size" % [kind, i])
			t.check(sk.org == Vector2(lk.org) and sk.sh_org == Vector2(lk.sh_org), "%s %d: anchors" % [kind, i])
		t.check(Skins.texture_for(kind, 0) == Skins.texture_for(kind, 0), kind + ": textures cached, not rebuilt")
	t.check(Skins.stack_of("destroyer", 0) != Vector2.ZERO, "the destroyer has a funnel top for smoke")
	t.check(Skins.facing_of(Vector2(0, 1)) == 2 and Skins.facing_of(Vector2(-1, -1)) == 5, "facing_of: south 2, north-west 5")

func test_fallbacks_never_crash(t) -> void:
	var fb: Dictionary = Skins.texture_for(SA.FALLBACK, 0)
	for bad in ["", "battleship", "Destroyer", null, 7, &"submarine"]:
		t.check(not Skins.has_kind(bad), "%s: not a known hull" % [bad])
		t.check(Skins.kind_of(bad) == SA.FALLBACK, "%s: falls back to %s" % [bad, SA.FALLBACK])
		var sk: Dictionary = Skins.texture_for(bad, 3, 2)
		t.check(sk.get("body") != null and sk.body == Skins.texture_for(SA.FALLBACK, 3).body, "%s: fallback textures" % [bad])
		t.check(Skins.night_lights(bad, 3).size() >= 1 and Skins.hit_of(bad, 3).size.x > 0.0, "%s: fallback lights and hit" % [bad])
	t.check(Skins.has_kind(&"destroyer") and Skins.kind_of(&"destroyer") == "destroyer", "a StringName id works")
	t.check(Skins.texture_for("destroyer", -1) == Skins.texture_for("destroyer", 7), "facing -1 wraps to 7")
	t.check(Skins.texture_for("destroyer", 9) == Skins.texture_for("destroyer", 1), "facing 9 wraps to 1")
	for era in [-3, 0, 1, 2, 3, 99]:
		t.check(Skins.texture_for("landing_craft", 2, era) == Skins.texture_for("landing_craft", 2), "era %d: the navy art" % era)
	t.check(fb.get("body") != null, "the fallback itself draws")
	t.check(SA.look("nonsense", 12) == SA.look(SA.FALLBACK, 4), "ship_art: unknown kind and facing 12 fall back too")

func test_scale_against_the_vessels(t) -> void:
	var ship: Rect2 = VA.hit_of(DT.V_SHIP, 0)
	var barge: Rect2 = VA.hit_of(DT.V_BARGE, 0)
	var dd: Rect2 = SA.hit_of("destroyer", 0)
	var pb: Rect2 = SA.hit_of("patrol_boat", 0)
	var lc: Rect2 = SA.hit_of("landing_craft", 0)
	t.check(dd.size.x >= ship.size.x * 1.25, "destroyer (%.0f) clearly longer than the cargo ship (%.0f)" % [dd.size.x, ship.size.x])
	t.check(absf(pb.size.x - barge.size.x) <= barge.size.x * 0.25, "patrol boat (%.0f) about barge size (%.0f)" % [pb.size.x, barge.size.x])
	t.check(lc.size.x > pb.size.x and lc.size.x < dd.size.x, "landing craft (%.0f) between the patrol boat and the destroyer" % lc.size.x)

func test_bake_report(t) -> void:
	t.check(Skins.bake_images() >= 0.0 and SA._looks.size() == SA.KINDS.size(), "bake_images bakes every hull (CPU side)")
	t.check(Skins.bake_images() < 5.0, "bake_images is a no-op once baked")
	var rep: Dictionary = SA.bake_all()
	t.check(float(rep.ms) >= 0.0 and (rep.per as Dictionary).size() == SA.KINDS.size(), "bake report per hull")
	t.check(int(rep.bytes) > 0 and int(rep.bytes) < 8 * 1024 * 1024, "texture memory under 8 MB (%d bytes)" % int(rep.bytes))
	print("SHIPART bake ms total=%.1f per=%s bytes=%d" % [float(rep.ms), rep.per, int(rep.bytes)])
