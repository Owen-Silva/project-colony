extends RefCounted
## Orbit art (lane orbit-6): the ships, shots and signs in the sky over a planet (ui/orbit_view.gd). Pictures only: no
## rules, no world, nothing is remembered between two frames. Every function draws on `ci` inside its own draw, in art
## pixels: the caller sets the scale first, positions are rounded here.
##
##   ship(ci, kind, at, dir, t, task)   kind Ships.Kind (0 transport 20 x 24, 1 fighter 22 x 14, 2 platform 34 x 22),
##                                      middle on `at`; dir 1 = mine (looks right), -1 = a foe's (looks left);
##                                      task Orbit.Task (0 stand by, 1 attack, 2 block)
##   glow(ci, kind, at, dir, t)         nothing: the fire of its engine is in the ship's own picture (see there)
##   shot(ci, from, to, kind, p)        kind 0 ship at ship, 1 ship at the ground, 2 ground launcher at a ship
##   hit(ci, at, p)                     a shot that lands
##   wreck(ci, kind, at, p)             a ship that breaks up
##   launcher(ci, at, t)                a sky launcher at the edge of the planet, `at` = the ground under it
##   pod(ci, at, p)                     soldiers falling: hot first, then under a parachute; `at` = its middle
##   mark(ci, at, p)                    the closing ring on the ground before a shot comes down
##
## Mine and a foe's are told apart three times: the FLAG's shape (square / cut into two tails), the HULL (white and
## round / steel with spikes) and the colour (teal / red). The sign on the flag is the task: two bars = stand by,
## crossed swords = attack, a shield = block. The transport is the rocket of the pad (game/art/space_art.gd).
##
## Everything is baked once into ONE texture (_bake), so a full sky is one draw batch; warm() bakes ahead of time. A
## ship is one draw: each kind, side, task and step of the fire has its own picture.

const P = preload("res://game/art/palette.gd")
const Px = preload("res://game/art/px.gd")

const KINDS := ["transport", "fighter", "platform"]
const BOX := [Vector2i(20, 24), Vector2i(22, 14), Vector2i(34, 22)]
const SHOTS := ["shell", "bomb", "rocket"]
const DIRS := 16                 # a shot is baked in this many directions
const HITS := 5
const RINGS := 7
## The closing ring, step by step: half its width, half its height, how long the ticks are across and down.
const RING_STEPS := [[12, 8, 6, 4], [11, 7, 6, 4], [10, 7, 5, 4], [9, 6, 5, 3], [8, 5, 4, 3], [7, 5, 4, 3], [6, 4, 3, 2]]
const NEXT := [Vector2i.LEFT, Vector2i.RIGHT, Vector2i.UP, Vector2i.DOWN]
const PIECES := 5                # a wreck breaks into this many
const FLAMES := 3
const CHUTE_AT := 0.6            # share of the fall where the parachute opens
const ATLAS_W := 256

## Where hull and flag stand in the box: [mine, a foe's] for each kind.
const HULL_AT := [[Vector2i(3, 2), Vector2i(0, 2)], [Vector2i(0, 0), Vector2i(0, 0)], [Vector2i(0, 0), Vector2i(0, 0)]]
const FLAG_AT := [[Vector2i(0, 0), Vector2i(13, 0)], [Vector2i(0, 0), Vector2i(15, 0)], [Vector2i(4, 0), Vector2i(23, 0)]]
const POLE_H := [11, 8, 10]

## One letter = one colour of the game's palette; '.' = nothing.
static func _inks() -> Dictionary:
	return {
		"#": P.INK, "s": P.INK_SOFT,
		"a": P.CERAMIC[1], "b": P.CERAMIC[2], "c": P.CERAMIC[3], "d": P.CERAMIC[4],
		"1": P.METAL[1], "2": P.METAL[2], "3": P.METAL[3], "4": P.METAL[4], "5": P.SLATE[1],
		"q": P.ROOF[1], "r": P.ROOF[2], "o": P.ROOF[3], "p": P.ROOF[4],
		"j": P.BRASS[1], "k": P.BRASS[2], "l": P.BRASS[3], "m": P.BRASS[4],
		"t": P.CLOTH_TEAL[0], "u": P.CLOTH_TEAL[1], "v": P.CLOTH_TEAL[2], "w": P.CLOTH_TEAL[3],
		"n": P.CLOTH_RED[0], "e": P.CLOTH_RED[1], "f": P.CLOTH_RED[2], "g": P.CLOTH_RED[3],
		"x": P.GLASS[2], "y": P.GLASS[4], "z": P.GLASS[5], "L": P.LIT, "H": P.LIT_HI,
		"A": P.FIRE[1], "B": P.FIRE[2], "C": P.FIRE[3], "D": P.FIRE[4],
		"E": P.CONCRETE[1], "F": P.CONCRETE[2], "G": P.CONCRETE[3], "I": P.CONCRETE[4],
	}

const MAPS := {
	"transport.own": [
		"........#........",
		".......#o#.......",
		"......#por#......",
		".....#poorq#.....",
		".....#poorq#.....",
		"....#pooorrq#....",
		"....#mllkkkj#....",
		"....#ddkkkba#....",
		".##.#dlHLLja#.##.",
		"#or##dlLLLja##or#",
		"#prq#ddjjjba#prq#",
		"#lkj#wvvvvuu#lkj#",
		"#dca#vvvvuut#dca#",
		"#dca#poooorq#dca#",
		"#orq#ddcccba#orq#",
		"#dca#d5c5b5a#dca#",
		"#dca#5c5b5a5#dca#",
		"#321#3322211#321#",
		"#####1#####1#####",
		".#1#.#21#21#.#1#.",
		".###.#######.###.",
	],
	"transport.foe": [
		".........#.........",
		"........#g#........",
		"........#f#........",
		".......#gfe#.......",
		".......#gfe#.......",
		"......#gfffe#......",
		".....#4332211#.....",
		".....#43sss21#.....",
		".##..#3sggfs1#..##.",
		".#g#.#3ssfss1#.#g#.",
		".#fe##43sss21##ge#.",
		"#gfe##gfffeen##gfe#",
		"#321##fgfefen##321#",
		"#321##4332211##321#",
		"#221##4322211##221#",
		"#gfe##4s3s2s1##gfe#",
		"#221##s3s2s1s##221#",
		"#321##3322211##321#",
		"g#1#######1####1##e",
		"f#21#.#21#21#.#21#e",
		"##.##.#######.##.##",
	],
	"fighter.own": [
		"......................",
		"......................",
		"......................",
		"...........#####......",
		"..........#zyyxx#.....",
		".........#zyyxxx##....",
		"..#######yyxxxxx1###..",
		".#4332dddddddddddpoo#.",
		"#554321cccccccccccoorq",
		"#5532211ccwvvvucccorq#",
		"#543211bbbwvvvubbbrq#.",
		".#3211#aawvvvuaaa###..",
		"..#####wvvvvu#####....",
		"......#######.........",
	],
	"fighter.foe": [
		"......................",
		"......................",
		"......................",
		"......................",
		".......#####..........",
		"......#gffee#.........",
		"...###ggfffee####.....",
		"###4444444443333#####.",
		"43333333333333332123##",
		"###222gfffe2222221245#",
		"...###gfffe11111111235",
		".....#gffe########123#",
		"....#gfee#.......####.",
		"...#####..............",
	],
	"platform.own": [
		"..................................",
		"................#######...........",
		"...............#4333221#..........",
		"..............#433322211#######...",
		"..............#wvvvvvuut1433221#..",
		"..............#vvvvvuutt5211115#..",
		"..............#43322211#########..",
		"...............#33222111#.........",
		"..............#3322211111#........",
		"#######.##################.#######",
		"#zyuyx#.#mddddddddddddddb#.#zyuyx#",
		"#yxuxx#.#dcccccccccccccba#.#yxuxx#",
		"#xxuxx###jkkkkkkkkkkkkkkj###xxuxx#",
		"#uuuuu#3#b#HL#b#HL#b#HL#a#2#uuuuu#",
		"#yxuxx###b#LL#b#LL#b#LL#a###yxuxx#",
		"#xxuxx#..#abbbbbbbbbbbaa#..#xxuxx#",
		"#xxuxx#...##wvvvvvvuut##...#xxuxx#",
		"#######....#43322222111#...#######",
		"............###21115###...........",
		"...........#43322111115#..........",
		"...........#############..........",
		"..................................",
	],
	"platform.foe": [
		"..................................",
		"...........######.................",
		"..........#432221#................",
		"...#######4322211#................",
		"..#4332211gfffeen#................",
		"..#2111155gffeeenn#...............",
		"...########4322211#...............",
		"..........#33222111#..............",
		".........#332221111#..............",
		"...####.##################.####...",
		"..#gee#.#4444444444444331#.#eeg#..",
		"..#efn#.#3222222222222221#.#nfe#..",
		"#ggffe###gfegfegfegfegfef###effgg#",
		".#nefn#3#2#ff#2#ff#2#ff#1#1#nfen#.",
		"#ggffe###1#fe#2#fe#2#fe#1###effgg#",
		"..#efn#..#12222222222211#..#nfe#..",
		"..#fen#...##gffffffeen##...#nef#..",
		"...####....#4332222211#....####...",
		"..........#43#32221#11#...........",
		"..........#3#.#221#.#1#...........",
		"..........##..#211#..##...........",
		"..............####................",
	],
	"flag.own": [
		"#######",
		"#wvvvvk",
		"#vvvvuk",
		"#vvvvuj",
		"#vvvvuj",
		"#vvvuuj",
		"######j",
	],
	"flag.foe": [
		"#######",
		"kgffff#",
		"kffffe#",
		"jffffe#",
		"jffffe#",
		"jfffee#",
		"jfe#fe#",
		"j##.##.",
	],
	"sign.0": [
		".....",
		"dd.dd",
		"dd.dd",
		"dd.dd",
		".....",
	],
	"sign.1": [
		"d...d",
		".d.d.",
		"..d..",
		".d.d.",
		"l...l",
	],
	"sign.2": [
		"ddddd",
		"d...d",
		"d...d",
		".d.d.",
		"..d..",
	],
	"flame.main.0": [
		"BCDDDCB",
		"BCDDDCB",
		"ABCDCBA",
		".BCDCB.",
		".ABCBA.",
		"..ABA..",
		"...A...",
	],
	"flame.main.1": [
		"BCDDDCB",
		"BCDDDCB",
		"ABCDCBA",
		".ABCBA.",
		"..BCB..",
		"..ABA..",
		".......",
	],
	"flame.main.2": [
		"BCDDDCB",
		"BCDDDCB",
		".BCDCB.",
		".ABCBA.",
		"..ABA..",
		"...A...",
		".......",
	],
	"flame.side.0": [
		"BDB",
		"BDB",
		"BCB",
		"ABA",
		".A.",
	],
	"flame.side.1": [
		"BDB",
		"BDB",
		"BCB",
		".A.",
		"...",
	],
	"flame.side.2": [
		"BDB",
		"BCB",
		"ABA",
		".A.",
		"...",
	],
	"flame.back.0": [
		"...ABBCCD",
		".ABBCCDDD",
		"ABBCCDDDD",
		".ABBCCDDD",
		"...ABBCCD",
	],
	"flame.back.1": [
		"....ABBCD",
		"..ABBCCDD",
		".ABBCDDDD",
		"..ABBCCDD",
		"....ABBCD",
	],
	"flame.back.2": [
		"....ABBCD",
		"...ABCCDD",
		"..ABCCDDD",
		"...ABCCDD",
		"....ABBCD",
	],
	"flame.wide.0": [
		"BCCDDDDDCCB",
		"BCCDDDDDCCB",
		"ABBCCCCCBBA",
		"..AABBBAA..",
		"....AAA....",
	],
	"flame.wide.1": [
		"BCCDDDDDCCB",
		"ABCCDDDCCBA",
		".ABBCCCBBA.",
		"...ABBBA...",
		".....A.....",
	],
	"flame.wide.2": [
		"BCCDDDDDCCB",
		"ABCCDDDCCBA",
		".AABBCBBAA.",
		"....ABA....",
		"...........",
	],
	"pod": [
		"....#####....",
		"....#poq#....",
		"...#kkjjj#...",
		"...#ddcbb#...",
		"..#ddcccba#..",
		"..#dccc##a#..",
		".#dzyc#32#a#.",
		".#dyxc#32#a#.",
		".#dccc#k1#a#.",
		".#oooo#31#q#.",
		"#jkkkkkkkkjj#",
		"#5jjjjjjj555#",
		".###########.",
	],
	"pod.heat": [
		"A.............A",
		"A.............A",
		"A.............A",
		"BA...........AB",
		"BA...........AB",
		"CB...........BC",
		"CB...........BC",
		"CC...........CC",
		"DC...........CD",
		"BDDDDDDDDDDDDDB",
		".ABCCCCCCCCCBA.",
		"...AABBBBBAA...",
	],
	"pod.chute0": [
		"...#####...",
		"..#dorod#..",
		".#ddorocc#.",
		".#dcorqcb#.",
		".##s#s#s##.",
		"...s.s.s...",
		"...s.s.s...",
	],
	"pod.chute1": [
		"....#####....",
		"..##dorod##..",
		".#dddoroccc#.",
		"#dddoorooccb#",
		"#ddcoorqoccb#",
		"#d##oo#rq##b#",
		"##.s##.##s.##",
		".s..s...s..s.",
		"..s..s.s..s..",
		"...s.s.s.s...",
		"....sssss....",
	],
	"launcher": [
		"...#...#...",
		"..#o#.#o#..",
		".#por#por#.",
		".#dcb#dcb#.",
		".#oor#oor#.",
		".#dcb#dcb#.",
		"#443322211#",
		"#kkkkkkjjj#",
		"#321###321#",
		"#IIIGGGFFF#",
		"#IGGGGFFFE#",
		"###########",
	],
}

# ---------------------------------------------------------------- the eight pictures

static func ship(ci: CanvasItem, kind: int, at: Vector2, dir: int, t: float, task: int) -> void:
	var fire := int(absf(t) * 7.0 + absf(at.y) * 0.37) % FLAMES   # ships at other heights burn out of step
	_put(ci, N_SHIP + clampi(kind, 0, 2) * 18 + (0 if dir >= 0 else 9) + clampi(task, 0, 2) * FLAMES + fire, at.round())

## Paints nothing since the fire became a part of ship(): two draws for each ship were the largest cost of a full sky.
## The screen may still call it.
static func glow(_ci: CanvasItem, _kind: int, _at: Vector2, _dir: int, _t: float) -> void:
	pass

static func shot(ci: CanvasItem, from: Vector2, to: Vector2, kind: int, p: float) -> void:
	var k := clampi(kind, 0, 2)
	var way := to - from
	var at := from.lerp(to, clampf(p, 0.0, 1.0))
	if k == 2:   # the rocket from the ground leaves smoke where it was
		var l := maxf(way.length(), 1.0)
		for i in range(3, 0, -1):
			var back := p - (i * 5.0 + 4.0) / l
			if back > 0.0:
				_put(ci, N_PUFF + i - 1, from.lerp(to, back).round())
	var a := posmod(roundi(way.angle() / TAU * DIRS), DIRS) if way != Vector2.ZERO else 0
	_put(ci, N_SHOT + k * DIRS + a, at.round())

static func hit(ci: CanvasItem, at: Vector2, p: float) -> void:
	_put(ci, N_HIT + clampi(int(p * HITS), 0, HITS - 1), at.round())

static func wreck(ci: CanvasItem, kind: int, at: Vector2, p: float) -> void:
	var k := clampi(kind, 0, 2)
	var q := clampf(p, 0.0, 1.0)
	var out := 1.0 - (1.0 - q) * (1.0 - q)
	var fade := Color(1, 1, 1, clampf((1.0 - q) / 0.3, 0.0, 1.0))
	for i in PIECES:
		var d: Vector2 = _drift(k, i)
		_put(ci, N_PIECE + k * PIECES + i, (at + d * out + Vector2(0, 7.0 * q * q)).round(), fade)
	for i in 3:   # three bursts, one after the other
		var b := (q - i * 0.12) / 0.42
		if b >= 0.0 and b < 1.0:
			hit(ci, at + [Vector2.ZERO, Vector2(-6, 3), Vector2(6, -3)][i] * (BOX[k].x / 22.0), b)

static func launcher(ci: CanvasItem, at: Vector2, _t: float) -> void:
	_put(ci, N_LAUNCHER, at.round())

static func pod(ci: CanvasItem, at: Vector2, p: float) -> void:
	var a := at.round()
	if p < CHUTE_AT:
		if p > 0.12:   # the air makes it hot
			_put(ci, N_HEAT, a)
	else:
		a.x += roundf(sin((p - CHUTE_AT) * 24.0))
		if p < CHUTE_AT + 0.08:
			_put(ci, N_CHUTE, a)
		else:
			_put(ci, N_CHUTE + 1, a)
	_put(ci, N_POD, a)

static func mark(ci: CanvasItem, at: Vector2, p: float) -> void:
	_put(ci, N_RING + clampi(int(p * RINGS), 0, RINGS - 1), at.round())

# ---------------------------------------------------------------- one texture for all of it

# where each family starts in the lists below (numbers, because words for every draw of every frame cost time)
const N_SHIP := 0                # + kind * 18 + side * 9 + task * 3 + step of the fire
const N_SHOT := 54               # + kind * DIRS + direction
const N_PUFF := 102
const N_HIT := 105
const N_RING := 110
const N_PIECE := 117             # + kind * PIECES + piece
const N_LAUNCHER := 132
const N_POD := 133
const N_HEAT := 134
const N_CHUTE := 135             # half open, open

static var _tex: ImageTexture
static var _src: Array[Rect2] = []   # number -> its place in the texture, empty edges cut off (less to paint)
static var _dst: Array[Rect2] = []   # number -> the same part, seen from the point it is drawn at
static var _names := {}              # words -> number, for tests and sheets: "ship.kind.side.task.fire", "ring.3", "pod"
static var _whole: Array[Rect2i] = []   # number -> where that part stood in the whole picture, and its size

## Bakes everything now (a menu can call it before the first sky opens). Safe to call again.
static func warm() -> void:
	if _tex == null:
		_bake()

static func names() -> Array:
	warm()
	return _names.keys()

## The whole picture of one name, for tests and sheets.
static func image(what: String) -> Image:
	warm()
	var n: int = _names[what]
	var im := Px.img(_whole[n].size.x, _whole[n].size.y)
	im.blit_rect(_tex.get_image(), Rect2i(_src[n]), _whole[n].position)
	return im

static func _put(ci: CanvasItem, n: int, at: Vector2, tone: Color = Color.WHITE) -> void:
	if _tex == null:
		_bake()
	var to := _dst[n]
	to.position += at
	ci.draw_texture_rect_region(_tex, to, _src[n], tone, false, false)

static func _bake() -> void:
	var inks := _inks()
	var all := []      # [number, picture, the point in it that is `at`]; the order is the order of the N_ numbers
	var words := {}
	var add := func(what: String, im: Image, point: Vector2i) -> void:
		words[what] = all.size()
		all.append([all.size(), im, point])
	for k in 3:
		for foe in 2:
			var fire := []
			for i in FLAMES:
				fire.append(_glow_image(inks, k, foe, i))
			for task in 3:
				var hull := _ship_image(inks, k, foe, task)
				for i in FLAMES:
					var im: Image = fire[i].duplicate()
					im.blend_rect(hull, Rect2i(Vector2i.ZERO, BOX[k]), Vector2i(20, 20) - BOX[k] / 2)
					add.call("ship.%d.%d.%d.%d" % [k, foe, task, i], im, Vector2i(20, 20))
	for k in 3:
		for a in DIRS:
			add.call("shot.%d.%d" % [k, a], _shot_image(k, a), Vector2i(10, 10))
	for i in 3:
		var im := _puff_image(i)
		add.call("puff.%d" % i, im, im.get_size() / 2)
	for i in HITS:
		add.call("hit.%d" % i, _hit_image(i), Vector2i(12, 12))
	for i in RINGS:
		add.call("ring.%d" % i, _ring_image(i), Vector2i(13, 9))
	for k in 3:
		for i in PIECES:
			add.call("piece.%d.%d" % [k, i], _piece_image(inks, k, i), BOX[k] / 2 + Vector2i.ONE)
	for e: Array in [["launcher", Vector2i(5, 11)], ["pod", Vector2i(6, 6)], ["pod.heat", Vector2i(7, 2)], ["pod.chute0", Vector2i(5, 12)], ["pod.chute1", Vector2i(6, 16)]]:
		add.call(e[0], _map_image(inks, e[0]), e[1])
	_src.resize(all.size())
	_dst.resize(all.size())
	_whole.resize(all.size())
	all.sort_custom(func(a, b): return a[1].get_used_rect().size.y > b[1].get_used_rect().size.y)   # shelves, tallest first
	var x := 1
	var y := 1
	var shelf := 0
	for e: Array in all:
		var u: Rect2i = e[1].get_used_rect()
		if x + u.size.x + 1 > ATLAS_W:
			x = 1
			y += shelf + 1
			shelf = 0
		var point: Vector2i = e[2]
		_src[e[0]] = Rect2(x, y, u.size.x, u.size.y)
		_dst[e[0]] = Rect2(Rect2i(u.position - point, u.size))
		_whole[e[0]] = Rect2i(u.position, e[1].get_size())
		x += u.size.x + 1
		shelf = maxi(shelf, u.size.y)
	var sheet := Px.img(ATLAS_W, y + shelf + 1)
	for e: Array in all:
		sheet.blit_rect(e[1], e[1].get_used_rect(), Vector2i(_src[e[0]].position))
	_names = words
	_tex = ImageTexture.create_from_image(sheet)

# ---------------------------------------------------------------- how each is made

static func _stamp(im: Image, inks: Dictionary, what: String, at: Vector2i) -> void:
	var rows: Array = MAPS[what]
	for y in rows.size():
		var row: String = rows[y]
		for x in row.length():
			var c := row[x]
			if c != ".":
				Px.put(im, at.x + x, at.y + y, inks[c])

static func _map_image(inks: Dictionary, what: String) -> Image:
	var im := Px.img(String(MAPS[what][0]).length(), MAPS[what].size())
	_stamp(im, inks, what, Vector2i.ZERO)
	return im

## `pad` leaves room around the box (the tests look there for cut off parts).
static func _ship_image(inks: Dictionary, k: int, foe: int, task: int, pad: int = 0) -> Image:
	var im := Px.img(BOX[k].x + pad * 2, BOX[k].y + pad * 2)
	var o := Vector2i(pad, pad)
	var f: Vector2i = o + FLAG_AT[k][foe]
	var side: String = ["own", "foe"][foe]
	var px := f.x + (6 if foe == 0 else 0)
	Px.rect(im, px - (1 if foe == 0 else 0), f.y + 7, 2, POLE_H[k] - 7, P.INK)
	Px.rect(im, px, f.y + 6, 1, POLE_H[k] - 6, P.BRASS[1])
	_stamp(im, inks, KINDS[k] + "." + side, o + HULL_AT[k][foe])
	_stamp(im, inks, "flag." + side, f)
	_stamp(im, inks, "sign.%d" % task, f + Vector2i(1, 1))
	return im

## Canvas 40 x 40, the ship's middle in the middle.
static func _glow_image(inks: Dictionary, k: int, foe: int, i: int) -> Image:
	var im := Px.img(40, 40)
	if k == 0:
		var left: int = 20 - 10 + HULL_AT[0][foe].x
		var y := 20 - 12 + 2 + 19
		_stamp(im, inks, "flame.main.%d" % i, Vector2i(left + (5 if foe == 0 else 6), y))
		_stamp(im, inks, "flame.side.%d" % ((i + 1) % FLAMES), Vector2i(left + 1, y))
		_stamp(im, inks, "flame.side.%d" % ((i + 2) % FLAMES), Vector2i(left + (13 if foe == 0 else 15), y))
	elif k == 1:
		_stamp(im, inks, "flame.back.%d" % i, Vector2i(2, 20 - 7 + 7))
		if foe == 1:
			im.flip_x()
	else:
		if foe == 0:
			_stamp(im, inks, "flame.wide.%d" % i, Vector2i(20 - 17 + 12, 20 - 11 + 20))
		else:
			_stamp(im, inks, "flame.side.%d" % i, Vector2i(20 - 17 + 15, 20 - 11 + 20))
	return im

## Which way piece i of a wreck goes: away from the middle.
static func _drift(k: int, i: int) -> Vector2:
	return _seed(k, i) * Vector2(1.5, 1.7) + Vector2(0, -2)

static func _seed(k: int, i: int) -> Vector2:
	if k == 1 and i == 0:
		return Vector2(-0.36, -0.10) * Vector2(BOX[k])   # the fighter is flat: at the corner of its box there is no hull
	return [Vector2(-0.30, -0.28), Vector2(0.30, -0.22), Vector2(0.02, 0.04), Vector2(-0.24, 0.32), Vector2(0.30, 0.28)][i] * Vector2(BOX[k])

## Piece i of the broken hull (the part of it nearest to seed i), burnt, with a hot edge where it tore; the canvas is
## the ship's box and 1 px around it.
static func _piece_image(inks: Dictionary, k: int, i: int) -> Image:
	var hull := Px.img(BOX[k].x + 2, BOX[k].y + 2)
	_stamp(hull, inks, KINDS[k] + ".own", Vector2i.ONE + HULL_AT[k][0])
	var im := Px.img(hull.get_width(), hull.get_height())
	var half := Vector2(hull.get_size()) * 0.5
	for y in im.get_height():
		for x in im.get_width():
			var c := hull.get_pixel(x, y)
			if c.a < 0.5:
				continue
			var at := Vector2(x + 0.5, y + 0.5) - half
			var near := 0
			var d0 := 1e9
			var d1 := 1e9
			for j in PIECES:
				var d := at.distance_to(_seed(k, j)) + Px.rand01(x / 2, y / 2, j) * 2.0
				if d < d0:
					d1 = d0
					d0 = d
					near = j
				elif d < d1:
					d1 = d
			if near != i:
				continue
			if d1 - d0 < 0.9:
				continue             # the crack
			if d1 - d0 < 2.2:
				c = P.FIRE[2] if Px.hash3(x, y, k) % 3 == 0 else P.INK_SOFT
			elif c != P.INK:
				c = c.lerp(P.INK_SOFT, 0.38)
			im.set_pixel(x, y, c)
	return im

## One shot in direction a of DIRS, 21 x 21, middle on its middle. Solid parts have the ink line; the fire has none.
static func _shot_image(k: int, a: int) -> Image:
	var im := Px.img(21, 21)
	var fwd := Vector2.from_angle(a * TAU / DIRS)
	var side := fwd.orthogonal()
	var lit := 1.0 if side.dot(Vector2(-0.7, -0.7)) > 0.0 else -1.0
	var body := Px.img(21, 21)
	for y in 21:
		for x in 21:
			var d := Vector2(x - 10, y - 10)
			var u := d.dot(fwd)
			var v := d.dot(side) * lit       # > 0 = the side in the light
			var w := absf(v)
			var c := Color(0, 0, 0, 0)
			var f := Color(0, 0, 0, 0)
			match k:
				0:   # shell: short and round, brass
					if u > -2.6 and u < 3.6 and w < (1.6 if u < 1.6 else 1.0):
						c = P.BRASS[3] if v > 0.4 else (P.BRASS[2] if v > -0.7 else P.BRASS[1])
					f = _tail(u, w, -2.6, 6.0, 1.7)
				1:   # bomb: thick, dark, a red nose
					if u > -3.6 and u < 4.6 and w < (2.7 if u < 2.4 else 1.7):
						var ramp: Array = P.ROOF if u > 1.8 else P.METAL
						c = ramp[3] if v > 1.0 else (ramp[2] if v > -1.0 else ramp[1])
					f = _tail(u, w, -3.6, 6.4, 2.9)
				_:   # rocket: long and slim, white, fins at its foot
					if u > -4.6 and u < 6.6 and w < (1.6 if u < 3.4 else 0.8):
						var ramp: Array = P.ROOF if u > 2.0 else [P.CERAMIC[1], P.CERAMIC[2], P.CERAMIC[3], P.CERAMIC[4], P.CERAMIC[4]]
						c = ramp[3] if v > 0.4 else (ramp[2] if v > -0.7 else ramp[1])
					elif u > -5.0 and u < -2.0 and w < 3.2:
						c = P.ROOF[2] if v > 0.0 else P.ROOF[1]
					f = _tail(u, w, -4.6, 4.4, 1.6)
			if c.a > 0.0:
				body.set_pixel(x, y, c)
			elif f.a > 0.0:
				im.set_pixel(x, y, f)
	Px.outline(body, P.INK)
	Px.paste(im, body, 0, 0)
	return im

## Fire behind a shot: from u0 backwards, l long, half as wide as w0 at its start.
static func _tail(u: float, w: float, u0: float, l: float, w0: float) -> Color:
	var b := (u0 - u) / l
	if b < 0.0 or b > 1.0 or w > w0 * (1.0 - b * 0.8):
		return Color(0, 0, 0, 0)
	return P.FIRE[4] if b < 0.35 and w < w0 * 0.5 else (P.FIRE[3] if b < 0.45 else (P.FIRE[2] if b < 0.75 else P.FIRE[1]))

static func _puff_image(i: int) -> Image:
	var im := Px.img(11, 11)
	_ball(im, Vector2(5.5, 5.5), 2.4 + i * 0.7, [P.CONCRETE[2], P.CONCRETE[3], P.CONCRETE[4]], i)
	return im

## A round lump in three tones, lit from the top left, its edge a little uneven.
static func _ball(im: Image, c: Vector2, r: float, ramp: Array, seed: int) -> void:
	for y in range(floori(c.y - r) - 1, ceili(c.y + r) + 1):
		for x in range(floori(c.x - r) - 1, ceili(c.x + r) + 1):
			var d := Vector2(x + 0.5, y + 0.5) - c
			if d.length() > r + (Px.rand01(x / 2, y / 2, seed) - 0.5) * 0.8:
				continue
			var l := (d + Vector2(r, r) * 0.32).length() / r
			Px.put(im, x, y, ramp[2] if l < 0.55 else (ramp[1] if l < 1.02 else ramp[0]))

## A hit, 25 x 25: a flash, a burst, fire, smoke, the last of the smoke.
static func _hit_image(i: int) -> Image:
	var im := Px.img(25, 25)
	var c := Vector2(12.5, 12.5)
	var fire := [P.FIRE[1], P.FIRE[2], P.FIRE[3]]
	var smoke := [P.CONCRETE[1], P.CONCRETE[2], P.CONCRETE[3]]
	if i <= 1:
		var r := 4.6 if i == 0 else 8.6
		for y in 25:
			for x in 25:
				var d := Vector2(x + 0.5, y + 0.5) - c
				var point := 0.58 + 0.42 * pow(absf(cos(d.angle() * 4.0 + 0.35 * i)), 2.0)
				var q := d.length() / (r * point)
				if q < 1.0:
					im.set_pixel(x, y, P.FIRE[4] if q < 0.5 else (P.FIRE[3] if q < 0.72 else (P.FIRE[2] if q < 0.88 else P.FIRE[1])))
	elif i == 2:
		for e in [[Vector2(-4, 2), 4.0], [Vector2(4, 3), 3.6], [Vector2(3, -4), 3.8], [Vector2(-3, -4), 3.4]]:
			_ball(im, c + e[0], e[1], smoke, 3)
		for e in [[Vector2(-2, 0), 4.0], [Vector2(3, 1), 3.4], [Vector2(0, -3), 3.0]]:
			_ball(im, c + e[0], e[1], fire, 5)
		_ball(im, c + Vector2(-0.5, -0.5), 2.2, [P.FIRE[3], P.FIRE[4], P.FIRE[4]], 7)
	elif i == 3:
		for e in [[Vector2(-6, 2), 3.6], [Vector2(6, 3), 3.2], [Vector2(4, -6), 3.4], [Vector2(-4, -6), 3.0], [Vector2(0, 5), 3.0]]:
			_ball(im, c + e[0], e[1], smoke, 11)
		_ball(im, c + Vector2(-1, -1), 2.4, fire, 9)
	else:
		for e in [[Vector2(-8, 0), 2.2], [Vector2(8, 2), 1.8], [Vector2(5, -8), 2.0], [Vector2(-5, -8), 1.7], [Vector2(0, 6), 1.6]]:
			_ball(im, c + e[0], e[1], smoke, 13)
	return im

## The closing ring, 27 x 19, seen flat on the ground, and four ticks that point in: a red line, a white one inside it
## (one of the two is seen on any ground), the ink only outside. Its inside stays free at every step.
static func _ring_image(i: int) -> Image:
	var im := Px.img(27, 19)
	var c := Vector2i(13, 9)
	var rx: int = RING_STEPS[i][0]
	var ry: int = RING_STEPS[i][1]
	var left := {}
	for y in range(-ry, ry + 1):
		var half := int((rx + 0.5) * sqrt(1.0 - pow(y / (ry + 0.5), 2.0)))
		for x in range(-half, half + 1):
			left[Vector2i(x, y)] = true
	for q: Vector2i in left:
		for d: Vector2i in NEXT:
			if not left.has(q + d):
				Px.put(im, c.x + q.x + d.x, c.y + q.y + d.y, P.INK)
	for n in 2:
		var line := left.keys().filter(func(q): return NEXT.any(func(d): return not left.has(q + d)))
		for q: Vector2i in line:
			left.erase(q)
			im.set_pixelv(c + q, P.CERAMIC[4] if n == 1 else (P.CLOTH_RED[3] if q.x + q.y <= -2 else P.CLOTH_RED[2]))
	for e: Array in [[rx, RING_STEPS[i][2], 3, Vector2i.RIGHT], [ry, RING_STEPS[i][3], 2, Vector2i.DOWN]]:
		for s: int in [1, -1]:
			for n in e[1]:
				var q: Vector2i = c + e[3] * s * (e[0] - 1 - n)
				im.set_pixelv(q, P.CLOTH_RED[2])
				if n < e[1] - e[2]:   # thicker at the ring
					im.set_pixelv(q + Vector2i(e[3].y, e[3].x), P.CLOTH_RED[2])
					im.set_pixelv(q - Vector2i(e[3].y, e[3].x), P.CLOTH_RED[2])
	return im
