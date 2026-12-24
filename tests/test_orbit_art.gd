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

const SIDES := [Vector2i.LEFT, Vector2i.RIGHT, Vector2i.UP, Vector2i.DOWN]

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

## The ship without its fire.
static func _hull(k: int, foe: int, task: int) -> Image:
	return OA._ship_image(OA._inks(), k, foe, task)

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
	t.check(names.size() == 137, "137 pictures (%d)" % names.size())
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

## A ship is ONE draw: its number leads to a picture with hull, flag, sign and fire, and the fire moves.
func test_orbit_art_ship_is_one_picture(t) -> void:
	var fires := [Color(OA.P.FIRE[1]), Color(OA.P.FIRE[2]), Color(OA.P.FIRE[3]), Color(OA.P.FIRE[4])]
	for k in 3:
		for foe in 2:
			for task in 3:
				var hull := _hull(k, foe, task)
				var o: Vector2i = Vector2i(20, 20) - OA.BOX[k] / 2
				var was: Image = null
				for i in OA.FLAMES:
					var what := "ship.%d.%d.%d.%d" % [k, foe, task, i]
					t.check(OA._names[what] == OA.N_SHIP + k * 18 + foe * 9 + task * 3 + i, "%s has number %d" % [what, OA._names[what]])
					var im: Image = OA.image(what)
					var lost := 0
					var fire := 0
					for y in 40:
						for x in 40:
							if _solid(hull, x - o.x, y - o.y):
								lost += 1 if im.get_pixel(x, y) != hull.get_pixel(x - o.x, y - o.y) else 0
							elif _solid(im, x, y):
								fire += 1 if im.get_pixel(x, y) in fires else 0
					t.check(lost == 0, "%s: %d px of the ship are not on top" % [what, lost])
					t.check(fire >= 4, "%s: %d px of fire" % [what, fire])
					t.check(was == null or was.get_data() != im.get_data(), "%s: the fire stands still" % what)
					was = im

## The numbers the drawing uses lead to the pictures they should.
func test_orbit_art_numbers(t) -> void:
	OA.warm()
	for e: Array in [["shot.0.0", OA.N_SHOT], ["shot.2.15", OA.N_SHOT + 47], ["puff.0", OA.N_PUFF], ["hit.0", OA.N_HIT], ["ring.0", OA.N_RING],
			["piece.0.0", OA.N_PIECE], ["piece.2.4", OA.N_PIECE + 14], ["launcher", OA.N_LAUNCHER], ["pod", OA.N_POD], ["pod.heat", OA.N_HEAT],
			["pod.chute0", OA.N_CHUTE], ["pod.chute1", OA.N_CHUTE + 1]]:
		t.check(OA._names[e[0]] == e[1], "%s is number %d, drawn as %d" % [e[0], OA._names[e[0]], e[1]])

func test_orbit_art_mine_and_foe(t) -> void:
	for k in 3:
		var d := _apart(_hull(k, 0, 0), _hull(k, 1, 0))
		print("    orbit art: kind %d, mine and foe %.2f apart" % [k, d])
		t.check(d >= 0.25, "kind %d: outline of mine and a foe's only %.2f apart" % [k, d])

func test_orbit_art_kinds(t) -> void:
	for foe in 2:
		for e: Array in [[0, 1], [0, 2], [1, 2]]:
			var d := _apart(_hull(e[0], foe, 0), _hull(e[1], foe, 0))
			print("    orbit art: side %d, kinds %d and %d %.2f apart" % [foe, e[0], e[1], d])
			t.check(d >= 0.4, "side %d: outlines of kinds %d and %d only %.2f apart" % [foe, e[0], e[1], d])

func test_orbit_art_tasks(t) -> void:
	for k in 3:
		for foe in 2:
			for e: Array in [[0, 1], [0, 2], [1, 2]]:
				var a: Image = _hull(k, foe, e[0])
				var b: Image = _hull(k, foe, e[1])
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

## The mark of a shot from the sky: at every step one clean ring with four ticks, never a face (two holes with ink round
## them), smaller each time.
func test_orbit_art_mark(t) -> void:
	var was := 999
	for i in OA.RINGS:
		var im: Image = OA.image("ring.%d" % i)
		var w := im.get_width()
		var h := im.get_height()
		var c := Vector2i(w / 2, h / 2)
		var wide := im.get_used_rect().size.x
		t.check(wide < was, "step %d: %d px wide after %d" % [i, wide, was])
		was = wide
		# the clear pixels one can reach from the edge are outside, the others are the inside of the ring
		var out := _flood(im, Vector2i.ZERO)
		for e: Vector2i in [Vector2i(w - 1, 0), Vector2i(0, h - 1), Vector2i(w - 1, h - 1)]:
			out.merge(_flood(im, e))
		var inside := _flood(im, c)
		t.check(out.size() > 0 and not out.has(c), "step %d: the ring is closed" % i)
		var clear := 0
		var ink := 0
		for y in h:
			for x in w:
				clear += 0 if _solid(im, x, y) else 1
				if im.get_pixel(x, y) == Color(OA.P.INK) and SIDES.any(func(d): return inside.has(Vector2i(x, y) + d)):
					ink += 1
		t.check(clear == out.size() + inside.size() and inside.size() >= 24, "step %d: one open inside of %d px (%d clear px are cut off)" % [i, inside.size(), clear - out.size() - inside.size()])
		t.check(ink == 0, "step %d: %d px of ink on the inside" % [i, ink])
		for d: Vector2i in SIDES:
			var half := (im.get_used_rect().size.x if d.y == 0 else im.get_used_rect().size.y) / 2
			var free := _reach(im, c, d)
			t.check(free >= 2 and half - 2 - free >= (2 if d.y == 0 else 1), "step %d: a tick points in from %s (%d px free of %d)" % [i, d, free, half - 2])

## The capsule that brings soldiers down is no egg: a flat heat shield wider than its shoulders, a window, a door.
func test_orbit_art_capsule(t) -> void:
	var im: Image = OA.image("pod")
	var wide := []
	for y in im.get_height():
		wide.append(range(im.get_width()).filter(func(x): return _solid(im, x, y)).size())
	var h := wide.size()
	t.check(wide[h - 2] == wide[h - 3] and wide[h - 2] - wide[h - 5] >= 2 and wide[h - 1] >= 9, "flat at the bottom, with a rim (%s)" % [wide])
	t.check(wide[0] <= wide[h - 2] / 2, "narrow at the top (%s)" % [wide])
	var glass := 0
	var door := 0
	for y in h:
		for x in im.get_width():
			glass += 1 if im.get_pixel(x, y) in [Color(OA.P.GLASS[2]), Color(OA.P.GLASS[4]), Color(OA.P.GLASS[5])] else 0
			door += 1 if im.get_pixel(x, y) in [Color(OA.P.METAL[1]), Color(OA.P.METAL[2]), Color(OA.P.METAL[3])] else 0
	t.check(glass >= 3, "a window of %d px" % glass)
	t.check(door >= 6, "a door of %d px" % door)
	for i in 2:   # the lines of the parachute are the lowest rows; the sky they are seen on is almost black
		var chute: Image = OA.image("pod.chute%d" % i)
		for y in range(chute.get_height() - 2, chute.get_height()):
			for x in chute.get_width():
				t.check(not _solid(chute, x, y) or chute.get_pixel(x, y).get_luminance() > 0.4, "parachute %d: a dark line at %d, %d" % [i, x, y])

## The platform is a station, not a ship of the sea: a wing stands free of its hull on both sides. A row of windows, not
## two: two look like the eyes of a face.
func test_orbit_art_platform_wings(t) -> void:
	for foe in 2:
		var im: Image = _hull(2, foe, 0)
		var tall := []
		for x in OA.BOX[2].x:
			tall.append(range(11, OA.BOX[2].y).filter(func(y): return _solid(im, x, y)).size())
		var last: int = OA.BOX[2].x - 1
		for e: Array in [[tall.slice(0, 5).max(), tall.slice(5, 11).min(), "left"], [tall.slice(last - 4, last + 1).max(), tall.slice(last - 10, last - 4).min(), "right"]]:
			t.check(e[0] >= 6 and e[1] <= 3, "side %d: the %s wing (%d px high) hangs on a thin arm (%d px)" % [foe, e[2], e[0], e[1]])
		var lit := [Color(OA.P.LIT), Color(OA.P.LIT_HI)] if foe == 0 else [Color(OA.P.CLOTH_RED[1]), Color(OA.P.CLOTH_RED[2])]
		var panes := 0
		for x in range(9, last - 8):
			panes += 1 if im.get_pixel(x, 13) in lit and not im.get_pixel(x - 1, 13) in lit else 0
		t.check(panes >= 3, "side %d: %d windows in a row" % [foe, panes])

## The clear pixels that hang together with `from`.
static func _flood(im: Image, from: Vector2i) -> Dictionary:
	var got := {}
	var todo := [from]
	while not todo.is_empty():
		var q: Vector2i = todo.pop_back()
		if got.has(q) or q.x < 0 or q.y < 0 or q.x >= im.get_width() or q.y >= im.get_height() or _solid(im, q.x, q.y):
			continue
		got[q] = true
		for d: Vector2i in SIDES:
			todo.append(q + d)
	return got

## Steps from `from` in direction d to the first painted pixel.
static func _reach(im: Image, from: Vector2i, d: Vector2i) -> int:
	for n in 30:
		var q := from + d * n
		if q.x < 0 or q.y < 0 or q.x >= im.get_width() or q.y >= im.get_height() or _solid(im, q.x, q.y):
			return n
	return 30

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
