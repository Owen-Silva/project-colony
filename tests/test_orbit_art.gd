extends RefCounted
## Lane orbit-6: ui/orbit_art.gd, the pictures of the sky screen, and the sky launcher on the ground. What the
## renderer paints (each call drawn alone, inside its box) is checked by tools/qa/orbit_art_shots.gd with a screen.

const OA = preload("res://ui/orbit_art.gd")
const AV = preload("res://game/army_view.gd")
const WArt = preload("res://game/art/recipes/army_walls.gd")

# the table of orbit-5: name -> its arguments, in this order
const TABLE := {
	"ship": ["ci", "kind", "at", "dir", "t", "task"],
	"glow": ["ci", "kind", "at", "dir", "t"],
	"shot": ["ci", "from", "to", "kind", "p"],
	"hit": ["ci", "at", "p"],
	"wreck": ["ci", "kind", "at", "p"],
	"launcher": ["ci", "at", "t"],
	"pod": ["ci", "at", "p"],
	"mark": ["ci", "at", "p"],
}

static func _solid(im: Image, x: int, y: int) -> bool:
	return x >= 0 and y >= 0 and x < im.get_width() and y < im.get_height() and im.get_pixel(x, y).a > 0.5

## How much two outlines differ, middle on middle: 0 the same, 1 nothing in common.
static func _apart(a: Image, b: Image) -> float:
	var w := maxi(a.get_width(), b.get_width())
	var h := maxi(a.get_height(), b.get_height())
	var oa := (Vector2i(w, h) - a.get_size()) / 2
	var ob := (Vector2i(w, h) - b.get_size()) / 2
	var differ := 0
	var either := 0
	for y in h:
		for x in w:
			var pa := _solid(a, x - oa.x, y - oa.y)
			var pb := _solid(b, x - ob.x, y - ob.y)
			either += 1 if pa or pb else 0
			differ += 1 if pa != pb else 0
	return differ / float(maxi(either, 1))

func test_orbit_art_table(t) -> void:
	var got := {}
	var scr: Script = load("res://ui/orbit_art.gd")   # asked as an object: the preloaded name is a class to the compiler
	for m: Dictionary in scr.get_script_method_list():
		var words := []
		for a: Dictionary in m.args:
			words.append(String(a.name).trim_prefix("_"))
		got[m.name] = words
	for what: String in TABLE:
		t.check(got.get(what, []) == TABLE[what], "%s takes %s, the screen calls it with %s" % [what, got.get(what, "nothing"), TABLE[what]])
	var src: String = scr.source_code
	t.check(not src.contains("draw_set_transform"), "a picture must not reset the scale the screen set")
	t.check(not src.contains("res://sim/"), "pictures only, no simulation")

func test_orbit_art_every_picture(t) -> void:
	var names: Array = OA.names()
	t.check(names.size() == 119, "119 pictures (%d)" % names.size())
	for what: String in names:
		var im: Image = OA.image(what)
		var r := im.get_used_rect()
		t.check(r.size.x >= 3 and r.size.y >= 3, "%s is drawn (%s)" % [what, r])
	t.check(OA._tex.get_width() <= 512 and OA._tex.get_height() <= 512, "one small texture (%s)" % OA._tex.get_size())

func test_orbit_art_ships_fit(t) -> void:
	t.check(OA.BOX == [Vector2i(20, 24), Vector2i(22, 14), Vector2i(34, 22)], "sizes of the table (%s)" % [OA.BOX])
	for k in 3:
		for foe in 2:
			for task in 3:
				var im: Image = OA._ship_image(OA._inks(), k, foe, task, 6)
				var room := Rect2i(Vector2i(6, 6), OA.BOX[k])
				t.check(room.encloses(im.get_used_rect()), "ship %d %d %d: %s leaves its box %s" % [k, foe, task, im.get_used_rect(), room])

func test_orbit_art_mine_and_foe(t) -> void:
	for k in 3:
		var d := _apart(OA.image("ship.%d.0.0" % k), OA.image("ship.%d.1.0" % k))
		print("    orbit art: kind %d, mine and foe %.2f apart" % [k, d])
		t.check(d >= 0.25, "kind %d: outline of mine and a foe's only %.2f apart" % [k, d])

func test_orbit_art_kinds(t) -> void:
	for foe in 2:
		for e: Array in [[0, 1], [0, 2], [1, 2]]:
			var d := _apart(OA.image("ship.%d.%d.0" % [e[0], foe]), OA.image("ship.%d.%d.0" % [e[1], foe]))
			print("    orbit art: side %d, kinds %d and %d %.2f apart" % [foe, e[0], e[1], d])
			t.check(d >= 0.4, "side %d: outlines of kinds %d and %d only %.2f apart" % [foe, e[0], e[1], d])

func test_orbit_art_tasks(t) -> void:
	for k in 3:
		for foe in 2:
			for e: Array in [[0, 1], [0, 2], [1, 2]]:
				var a: Image = OA.image("ship.%d.%d.%d" % [k, foe, e[0]])
				var b: Image = OA.image("ship.%d.%d.%d" % [k, foe, e[1]])
				var n := 0
				for y in a.get_height():
					for x in a.get_width():
						n += 1 if a.get_pixel(x, y) != b.get_pixel(x, y) else 0
				t.check(n >= 8, "ship %d %d: signs of tasks %d and %d differ by %d px" % [k, foe, e[0], e[1], n])

func test_orbit_art_shots(t) -> void:
	for a in OA.DIRS:
		for e: Array in [[0, 1], [0, 2], [1, 2]]:
			var d := _apart(OA.image("shot.%d.%d" % [e[0], a]), OA.image("shot.%d.%d" % [e[1], a]))
			t.check(d >= 0.3, "direction %d: shots %d and %d only %.2f apart" % [a, e[0], e[1], d])

func test_orbit_art_ground_launcher(t) -> void:
	for st in 2:
		var im := WArt.defence("sky_launcher", st)
		t.check(im.get_size() == WArt.WALL_SIZE and im.get_used_rect().size.x >= 12, "stage %d is drawn" % st)
		var key := 0
		for y in im.get_height():
			for x in im.get_width():
				var c := im.get_pixel(x, y)
				if c.a > 0.5 and c.r > 0.99 and c.g < 0.01:
					key += 1
					t.check(roundi(c.b * 255.0) in [200, 210, 220, 230], "stage %d: a pixel off the team ramp" % st)
		t.check(key >= 8, "stage %d carries the team colour (%d px)" % [st, key])
		t.check(WArt.defence("sky_launcher", st).get_data() == im.get_data(), "stage %d: same pixels every bake" % st)
		for kind: String in ["bunker", "mg_nest", "at_gun", "landmine", "aa_gun", "coastal_gun", "radar_post"]:
			var d := _apart(im, WArt.defence(kind, st))
			t.check(d >= 0.15, "stage %d: outline only %.2f from %s" % [st, d, kind])
	t.check(_apart(WArt.defence("sky_launcher", 0), WArt.defence("sky_launcher", 1)) >= 0.15, "broken looks broken")
	# its two cells of the army atlas, for mod_cell's d = 8
	t.check(AV.MOD_DEFS.find("sky_launcher") == 8 and AV.MOD_CELLS == 50, "cells 48 and 49")
	var atlas: Image = AV.mod_image()
	for st in 2:
		var at := Vector2i(((48 + st) % AV.MOD_COLS) * AV.MOD_PX, ((48 + st) / AV.MOD_COLS) * AV.MOD_PY)
		var ink := 0
		for y in WArt.WALL_SIZE.y:
			for x in WArt.WALL_SIZE.x:
				ink += 1 if _solid(atlas, at.x + x, at.y + y) else 0
		t.check(ink > 200, "cell %d is drawn (%d px)" % [48 + st, ink])
