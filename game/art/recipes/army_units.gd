extends RefCounted
## Army unit frames, drawn in code (Tiny Swords-inspired: chunky, bright, 1 px ink silhouette, lit top-left).
## Four sample sprites: militia (spear), swordsman (sword + heater shield), archer (bow), bandit_thug (club).
## Each one reads by SILHOUETTE alone at 1x: a tall spear over a brimmed kettle hat / a big shield in front with
## a crest on top / a bow arc in front with a pointed hood and quiver feathers / a hunched, spiky-haired brute
## with a knobbed club. Frames are 48x48, origin (24, 42) between the feet, facing RIGHT (the atlas bakes the
## mirrored LEFT frames). Team parts (militia tabard, swordsman shield + crest, archer hood) are painted in the
## KEY ramp; game/art/army_art.gd splits them into the white fill mask that the team shader tints.
## Shares the citizens' character kit (game/art/recipes/characters.gd): same body layout, arms, legs, seams,
## smears and impact bursts, so soldiers sit beside colonists without a style jump.

const P = preload("res://game/art/palette.gd")
const Px = preload("res://game/art/px.gd")
const C = preload("res://game/art/recipes/characters.gd")

const CELL := 48
const ORIGIN := Vector2i(24, 42)
const CLEAR := Color(0, 0, 0, 0)
## Team-colour key ramp (dark -> light): exact r 255, g 0, b 200 / 210 / 220 / 230 (+0.25 so float->byte
## truncation or rounding both land on the same byte). Nothing else in the palette has r 255 + g 0.
const KEY := [Color(1, 0, 200.25 / 255.0), Color(1, 0, 210.25 / 255.0), Color(1, 0, 220.25 / 255.0),
	Color(1, 0, 230.25 / 255.0)]

const KINDS := ["militia", "swordsman", "archer", "bandit_thug", "guard", "rifleman", "medic", "bandit_archer",
	"bandit_sapper", "bandit_boss"]
## Two-handed weapons (musket, great axe): the far hand rides the weapon, GRIP px up from the near hand.
const TWO_HAND := {"rifleman": 7.0, "bandit_boss": 5.0}
## Heads are drawn on a 20x20 layer, then padded onto a HEAD_W x HEAD_H canvas (20x20 at HEAD_P) so tall
## or wide headgear (the guard's crest, the boss's horns) has room.
const HEAD_W := 26
const HEAD_H := 25
const HEAD_P := Vector2i(3, 5)
## Below the ground line nothing is drawn (feet on row 41; rows 45+ stay empty).
const FLOOR_Y := 45
## The bandit archer's crude bow is canted forward: limb axis + forward direction.
const CANT_A := Vector2(-0.34, 0.94)
const CANT_F := Vector2(0.94, 0.34)
## The sapper's fuse end, from the keg centre.
const KEG_FUSE := Vector2(-3.0, -10.0)
const ANIMS := ["idle", "walk", "attack", "down"]

# 4-frame walk: contact / passing / contact / passing. Near leg, far leg [dx, lift], body bob, head (lags a
# frame), near-hand swing (opposite the near leg).
const WALK_FL := [[2, 0], [0, 0], [-2, 0], [0, 2]]
const WALK_BL := [[-2, 0], [0, 2], [2, 0], [0, 0]]
const WALK_BY := [0, -1, 0, -1]
const WALK_HB := [-1, 0, -1, 0]
const WALK_SW := [-1, 0, 1, 0]

## {anim: Array[Image]} for one kind: idle 2, walk 4, attack 3, down 1.
static func frames(kind: String) -> Dictionary:
	if not kind in KINDS:
		return {}
	var heads := {"open": _head(kind, false), "blink": _head(kind, true)}
	var base: Dictionary = _base_pose(kind)
	var out := {}
	var idle: Array[Image] = []
	for i in 2:
		var q := base.duplicate()
		q["by"] = i
		q["hb"] = i
		q["fi"] = i
		idle.append(_frame(kind, heads, q))
	out["idle"] = idle
	var walk: Array[Image] = []
	for i in 4:
		var q := base.duplicate()
		var sw: int = WALK_SW[i]
		q["fl"] = WALK_FL[i]; q["bl"] = WALK_BL[i]; q["by"] = WALK_BY[i]; q["hb"] = WALK_HB[i]
		q["fh"] = (base["fh"] as Vector2) + Vector2(sw, 0)
		q["bh"] = (base.get("bh", Vector2(-7, 2)) as Vector2) - Vector2(sw, 0)
		q["fi"] = i
		walk.append(_frame(kind, heads, q))
	out["walk"] = walk
	var atk: Array[Image] = []
	var ai := 0
	for q: Dictionary in _attack_poses(kind):
		var full := base.duplicate()
		full.merge(q, true)
		full["fi"] = ai
		ai += 1
		atk.append(_frame(kind, heads, full))
	out["attack"] = atk
	var dn: Array[Image] = [_down(kind, heads["blink"])]
	out["down"] = dn
	return out

# --- Poses -----------------------------------------------------------------------------------------

static func _base_pose(kind: String) -> Dictionary:
	match kind:
		"militia":   # spear upright in the near hand, tip well above the hat
			return {"fh": Vector2(6, 1), "bh": Vector2(-6, 2), "ta": -90.0, "sb": 8.0}
		"swordsman": # shield up in front (near arm), blade raised behind (far hand), ready to strike
			return {"fh": Vector2(6, 0), "bh": Vector2(-8, 0), "fa": -118.0}
		"archer":    # bow held out in front, string at rest
			return {"fh": Vector2(9, -2), "bh": Vector2(-6, 2), "draw": 0}
		"guard":     # tower shield planted in front, mace cocked upright behind; taller, wider, heavier
			return {"fh": Vector2(5, 0), "bh": Vector2(-8, -1), "fa": -125.0, "tall": 1}
		"rifleman":  # musket held across the body (port arms), bayonet up past the hat
			return {"fh": Vector2(4, 2), "ta": -60.0}
		"medic":     # staff upright in the far hand behind, near hand open in front
			return {"fh": Vector2(7, 0), "bh": Vector2(-9, -1)}
		"bandit_archer": # crude short bow canted forward, hunched
			return {"fh": Vector2(9, -1), "bh": Vector2(-6, 2), "draw": 0, "hunch": 1}
		"bandit_sapper": # pick held forward at chest height, powder keg on the back, hunched
			return {"fh": Vector2(6, 1), "bh": Vector2(-6, 2), "ta": -35.0, "hunch": 1}
		"bandit_boss":   # great axe up in both hands, blade by the face; 2 px taller and wider than the thug
			return {"fh": Vector2(5, 3), "ta": -62.0, "tall": 2}
		_:           # bandit: club brandished forward-up, hunched forward
			return {"fh": Vector2(6, 1), "bh": Vector2(-7, 2), "ta": -48.0, "lean": 1, "hunch": 1}

static func _attack_poses(kind: String) -> Array:
	match kind:
		"militia":   # draw back -> thrust (lunge, speed lines, hit) -> recover
			return [
				{"fh": Vector2(-1, -2), "ta": -6.0, "sb": 18.0, "lean": -1, "bh": Vector2(4, -2), "fl": [-1, 0], "bl": [-2, 0]},
				{"fh": Vector2(8, -2), "ta": -3.0, "sb": 22.0, "lean": 2, "bh": Vector2(9, -2), "fl": [2, 0], "bl": [-2, 0],
					"lines": true, "hit": true},
				{"fh": Vector2(5, -1), "ta": -28.0, "sb": 14.0, "lean": 1, "bh": Vector2(2, 1)},
			]
		"swordsman": # wind-up overhead -> swing (smear) -> strike (squash, burst)
			return [
				{"bh": Vector2(-6, -10), "fa": -160.0, "lean": -1, "by": -1, "hb": -1, "fh": Vector2(7, 0)},
				{"bh": Vector2(7, -5), "fa": -18.0, "lean": 2, "fh": Vector2(4, 1), "fl": [1, 0], "bl": [-2, 0],
					"smear": [-165.0, -18.0, 19.0, 5.0], "sc": "far"},
				{"bh": Vector2(8, 1), "fa": 32.0, "lean": 2, "by": 1, "hb": 1, "sq": 1, "fh": Vector2(4, 1),
					"fl": [1, 0], "bl": [-2, 0], "hit": true, "smear": [-70.0, 30.0, 16.5, 3.0], "sc": "far"},
			]
		"archer":    # nock -> full draw (lean back) -> release (string snaps, arrow streak)
			return [
				{"fh": Vector2(9, -3), "bh": Vector2(4, -3), "draw": 1},
				{"fh": Vector2(10, -3), "bh": Vector2(-3, -5), "draw": 2, "lean": -1},
				{"fh": Vector2(10, -3), "bh": Vector2(-7, -3), "draw": 3},
			]
		"guard":     # mace up overhead -> swing over the shield (smear) -> strike (squash, burst)
			return [
				{"bh": Vector2(-5, -11), "fa": -150.0, "lean": -1, "by": -1, "hb": -1},
				{"bh": Vector2(6, -9), "fa": -40.0, "lean": 1, "fl": [1, 0], "bl": [-2, 0],
					"smear": [-160.0, -35.0, 18.0, 5.0], "sc": "far"},
				{"bh": Vector2(8, -5), "fa": 8.0, "lean": 2, "by": 1, "hb": 1, "sq": 1, "fl": [1, 0], "bl": [-2, 0],
					"hit": true, "smear": [-80.0, 6.0, 16.0, 3.0], "sc": "far"},
			]
		"rifleman":  # shoulder + aim -> FIRE (recoil, muzzle flash) -> smoke
			return [
				{"fh": Vector2(5, -6), "ta": -4.0, "lean": -1},
				{"fh": Vector2(4, -6), "ta": -9.0, "lean": -2, "flash": true, "fl": [-1, 0]},
				{"fh": Vector2(5, -6), "ta": -4.0, "lean": -1, "smoke": true},
			]
		"medic":     # hand up (glow) -> reach out with a bandage (sparkles) -> sparkles drift up
			return [
				{"fh": Vector2(8, -5), "spark": 1},
				{"fh": Vector2(11, -1), "lean": 1, "spark": 2, "bandage": true, "fl": [1, 0]},
				{"fh": Vector2(8, 1), "spark": 3},
			]
		"bandit_archer": # nock -> full draw -> release
			return [
				{"fh": Vector2(9, -2), "bh": Vector2(4, -2), "draw": 1},
				{"fh": Vector2(10, -2), "bh": Vector2(-3, -4), "draw": 2, "lean": -1},
				{"fh": Vector2(10, -2), "bh": Vector2(-7, -2), "draw": 3},
			]
		"bandit_sapper": # pick up overhead -> swing (smear) -> point bites the ground (burst)
			return [
				{"fh": Vector2(0, -11), "ta": -115.0, "back": true, "lean": -1, "by": -1, "hb": -1, "bh": Vector2(-5, -1)},
				{"fh": Vector2(7, -5), "ta": -20.0, "lean": 2, "smear": [-150.0, -22.0, 19.0, 5.0], "sc": "near",
					"fl": [1, 0], "bl": [-2, 0]},
				{"fh": Vector2(8, -1), "ta": 30.0, "lean": 2, "by": 1, "hb": 2, "sq": 1, "hit": true,
					"fl": [1, 0], "bl": [-2, 0]},
			]
		"bandit_boss":   # axe heaved overhead -> cleave (big smear) -> blade bites the ground (burst, squash)
			return [
				{"fh": Vector2(-1, -12), "ta": -125.0, "back": true, "lean": -1, "by": -1, "hb": -1},
				{"fh": Vector2(4, -6), "ta": -40.0, "lean": 2, "smear": [-155.0, -25.0, 21.0, 6.0], "sc": "near",
					"fl": [1, 0], "bl": [-2, 0]},
				{"fh": Vector2(7, -5), "ta": 40.0, "lean": 2, "by": 1, "hb": 2, "sq": 1, "hit": true,
					"fl": [1, 0], "bl": [-2, 0]},
			]
		_:           # bandit: club up overhead -> smash (smear) -> impact on the ground (burst, squash)
			return [
				{"fh": Vector2(0, -11), "ta": -112.0, "back": true, "lean": -1, "by": -1, "hb": -1, "bh": Vector2(-5, -1)},
				{"fh": Vector2(7, -5), "ta": -20.0, "lean": 2, "smear": [-150.0, -22.0, 18.0, 5.0], "sc": "near",
					"fl": [1, 0], "bl": [-2, 0]},
				{"fh": Vector2(8, 2), "ta": 52.0, "lean": 2, "by": 1, "hb": 2, "sq": 1, "hit": true,
					"fl": [1, 0], "bl": [-2, 0]},
			]

# --- One standing frame ----------------------------------------------------------------------------

static func _frame(kind: String, heads: Dictionary, q: Dictionary) -> Image:
	var im := Px.img(CELL, CELL)
	var by: int = q.get("by", 0)
	var hunch: int = q.get("hunch", 0)
	var tall: int = q.get("tall", 0)
	var hb: int = q.get("hb", by) + hunch - tall
	var lean: int = q.get("lean", 0)
	var sq: int = q.get("sq", 0) + hunch
	var fi: int = q.get("fi", 0)
	var cx := 24.0 + lean
	var cy := 33.0 + by - tall
	var c := Vector2(cx, cy)
	var fl: Array = q.get("fl", [0, 0])
	var bl: Array = q.get("bl", [0, 0])
	var fh: Vector2 = c + q.get("fh", Vector2(6, 2))
	var bh: Vector2 = c + q.get("bh", Vector2(-7, 2))
	if TWO_HAND.has(kind):    # two-handed weapon: the far hand rides the shaft ahead of the near hand
		var grip: float = TWO_HAND[kind]
		var ga: float = q.get("ta", 0.0)
		bh = fh + Vector2.from_angle(deg_to_rad(ga)) * grip
	var sf := Vector2(cx + 3.0, cy - 3.0)
	var sb := Vector2(cx - 3.5, cy - 3.0)
	var sleeve := _sleeves(kind)
	var legs := _legs(kind)
	var keg := Vector2(cx - 12.0, cy - 1.0)   # slung low on the back so it sticks out past the shoulder
	var mfront: bool = q.get("mfront", false)
	var L: Image
	# back gear: archer quiver, bandit arrows stuck in the rope belt, sapper powder keg
	if kind == "archer" or kind == "bandit_archer" or kind == "bandit_sapper":
		L = Px.img(CELL, CELL)
		if kind == "archer":
			_quiver(L, cx, cy)
		elif kind == "bandit_archer":
			_belt_arrows(L, cx, cy)
		else:
			_keg(L, keg)
		C._layer_on(im, L)
	# far arm (+ the swordsman's blade, the guard's mace, the medic's staff)
	if (kind == "swordsman" or kind == "guard" or kind == "medic") and not mfront:
		L = Px.img(CELL, CELL)
		_far_gear(L, kind, q, bh)
		C._layer_on(im, L)
	L = Px.img(CELL, CELL)
	C._arm(L, sb, bh, sleeve[0], P.SKIN[1], P.SKIN[2])
	C._layer_on(im, L)
	# legs: far, near (the guard and the boss stand on thicker legs)
	L = Px.img(CELL, CELL)
	_leg_of(L, kind, 20 + bl[0], 37 + by - tall, 41 - bl[1], legs[0], legs[1], false)
	C._layer_on(im, L)
	L = Px.img(CELL, CELL)
	_leg_of(L, kind, 25 + fl[0], 37 + by - tall, 41 - fl[1], legs[1], legs[2], true)
	C._layer_on(im, L)
	# torso
	L = Px.img(CELL, CELL)
	_torso(L, kind, cx, cy, sq)
	C._layer_on(im, L)
	var back: bool = q.get("back", false)
	if back:
		_near(im, kind, q, sf, fh, bh, sleeve[1])
	# head (a 26x25 canvas, so helms, crests and horns can overhang the 20x20 face)
	var head: Image = heads["blink" if q.get("blink", false) else "open"]
	L = Px.img(CELL, CELL)
	_blit_at(L, head, Vector2i(int(cx) - 9 - HEAD_P.x, 12 + hb - HEAD_P.y))
	C._layer_on(im, L)
	if not back:
		_near(im, kind, q, sf, fh, bh, sleeve[1])
	if mfront:    # the guard's mace comes down over the top of the shield
		L = Px.img(CELL, CELL)
		_far_gear(L, kind, q, bh)
		C._layer_on(im, L)
	C._ink(im)
	# effects on empty pixels only: bow strings + arrow streak, muzzle flash + smoke, heal sparkles,
	# fuse spark, smear, speed lines, impact burst
	match kind:
		"archer":
			_bow_string(im, fh, bh, q.get("draw", 0))
		"bandit_archer":
			_bow_string(im, fh, bh, q.get("draw", 0), CANT_A, CANT_F, true)
		"rifleman":
			var ra: float = q.get("ta", 0.0)
			var u := Vector2.from_angle(deg_to_rad(ra))
			if q.get("flash", false):
				_muzzle_flash(im, fh + u * 14.0, u)
			if q.get("smoke", false):
				_smoke(im, fh + u * 14.0)
		"medic":
			_sparkles(im, fh, q.get("spark", 0))
		"bandit_sapper":
			_fuse_spark(im, keg + KEG_FUSE, fi)
	var sm: Array = q.get("smear", [])
	if not sm.is_empty():
		C._smear(im, sb if q.get("sc", "near") == "far" else sf, sm[2], sm[3], sm[0], sm[1])
	if q.get("lines", false):
		for k in 3:
			var y := roundi(fh.y) - 3 + k * 3
			C._fx_seg(im, Vector2(fh.x - 14 + k * 2, y), Vector2(fh.x - 6 + k * 2, y), P.WHITE)
	if q.get("hit", false):
		C._burst(im, _tip(kind, q, fh, bh), true)
	im.fill_rect(Rect2i(0, FLOOR_Y, CELL, CELL - FLOOR_Y), CLEAR)    # nothing below the ground band
	return im

## Where the weapon lands (for the impact burst).
static func _tip(kind: String, q: Dictionary, fh: Vector2, bh: Vector2) -> Vector2:
	match kind:
		"militia":
			var sb: float = q.get("sb", 8.0)
			return fh + Vector2.from_angle(deg_to_rad(q.get("ta", -90.0))) * (33.0 - sb)
		"swordsman":
			return bh + Vector2.from_angle(deg_to_rad(q.get("fa", 0.0))) * 14.0
		"guard":
			return bh + Vector2.from_angle(deg_to_rad(q.get("fa", 0.0))) * 9.5
		"bandit_sapper":    # the leading point of the pick
			var u := Vector2.from_angle(deg_to_rad(q.get("ta", 0.0)))
			return fh + u * 6.5 - u.orthogonal() * 5.0
		"bandit_boss":      # the middle of the axe's cutting edge
			var w := Vector2.from_angle(deg_to_rad(q.get("ta", 0.0)))
			return fh + w * 12.0 + Vector2(-w.y, w.x) * 7.0
		_:
			return fh + Vector2.from_angle(deg_to_rad(q.get("ta", 0.0))) * 10.0

## Far-hand gear, drawn behind the body: sword, mace, staff.
static func _far_gear(im: Image, kind: String, q: Dictionary, bh: Vector2) -> void:
	match kind:
		"swordsman":
			C._tool(im, "sword", bh, q.get("fa", -118.0))
		"guard":
			_mace(im, bh, q.get("fa", -125.0))
		"medic":
			_staff(im, Vector2(bh.x - 1.0, minf(bh.y + 9.0, 41.0)), bh + Vector2(1.0, -21.0))

## Near arm + the near-hand gear (spear / shield / bow / club / musket / pick / axe).
static func _near(im: Image, kind: String, q: Dictionary, sf: Vector2, fh: Vector2, bh: Vector2, sleeve: Color) -> void:
	var L := Px.img(CELL, CELL)
	var draw: int = q.get("draw", 0)
	match kind:
		"militia":
			_spear(L, fh, q.get("ta", -90.0), q.get("sb", 8.0))
		"archer":
			_bow(L, fh, Vector2(0, 1), Vector2(1, 0), 5.0 if draw == 2 else 3.0, draw == 2)
		"bandit_archer":
			_crude_bow(L, fh, CANT_A, CANT_F, 4.0 if draw == 2 else 2.5, draw == 2)
		"bandit_thug":
			_club(L, fh, q.get("ta", -48.0))
		"rifleman":
			_musket(L, fh, q.get("ta", -60.0))
		"bandit_sapper":
			_pick(L, fh, q.get("ta", -35.0))
		"bandit_boss":
			_great_axe(L, fh, q.get("ta", -62.0), 1.0)
	C._layer_on(im, L)
	L = Px.img(CELL, CELL)
	C._arm(L, sf, fh, sleeve, P.SKIN[2], P.SKIN[3])
	C._layer_on(im, L)
	if (kind == "archer" or kind == "bandit_archer") and (draw == 1 or draw == 2):
		L = Px.img(CELL, CELL)
		var nock := Vector2(fh.x - 3.0, fh.y) if draw == 1 else bh
		_arrow(L, nock, Vector2(fh.x + 4.0, fh.y))
		C._layer_on(im, L)
	L = Px.img(CELL, CELL)
	match kind:
		"swordsman":
			_shield(L, fh + Vector2(1, 0))
		"guard":
			_tower(L, fh + Vector2(2, 1), 6.0, 8.5)
		"medic":
			if q.get("bandage", false):
				_bandage(L, fh)
	C._layer_on(im, L)

static func _sleeves(kind: String) -> Array:
	match kind:
		"swordsman", "guard": return [P.METAL[1], P.METAL[2]]
		"bandit_thug", "bandit_boss": return [P.SKIN[1], P.SKIN[2]]      # bare, brawny arms
		"rifleman": return [KEY[1], KEY[2]]                              # coat sleeves
		"bandit_archer": return [P.DIRT[1], P.DIRT[2]]
		"bandit_sapper": return [P.CANVAS[0], P.CANVAS[1]]
		_: return [P.CLOTH_CREAM[1], P.CLOTH_CREAM[2]]   # padded gambeson sleeves / the medic's tunic

static func _legs(kind: String) -> Array:
	match kind:
		"swordsman", "guard": return [P.METAL[0], P.METAL[1], P.METAL[2]]    # greaves
		"bandit_thug", "bandit_archer", "bandit_sapper", "bandit_boss": return [P.BARK[0], P.BARK[1], P.BARK[2]]
		"rifleman": return [P.CLOTH_CREAM[1], P.CLOTH_CREAM[2], P.CLOTH_CREAM[3]]    # breeches
		_: return [P.LEATHER[0], P.LEATHER[1], P.LEATHER[2]]

## One leg: the guard and the boss get 4 px legs on 5 px boots; the rifleman gets dark gaiters.
static func _leg_of(im: Image, kind: String, x: int, top: int, bottom: int, base: Color, hi: Color, near: bool) -> void:
	if kind == "guard" or kind == "bandit_boss":
		var lx: int = x if near else x - 1
		Px.rect(im, lx, top, 4, bottom - top + 1, base)
		Px.rect(im, lx, top, 1, bottom - top - 1, hi)
		Px.rect(im, lx, bottom - 1, 5, 2, base)
		Px.rect(im, lx, bottom - 1, 2, 1, hi)
		return
	C._leg(im, x, top, bottom, base, hi)
	if kind == "rifleman":
		var g0: Color = P.STONE[1] if near else P.STONE[0]
		var g1: Color = P.STONE[2] if near else P.STONE[1]
		for y in range(bottom - 2, bottom + 1):
			for xx in range(x, x + 4):
				if Px.get_a(im, xx, y) > 0.5:
					im.set_pixel(xx, y, g1 if (xx == x and y < bottom) else g0)

## blit_rect clipped to the destination (the head canvas can hang off the cell edge).
static func _blit_at(dst: Image, src: Image, p: Vector2i) -> void:
	var r := Rect2i(p, src.get_size()).intersection(Rect2i(Vector2i.ZERO, dst.get_size()))
	if r.has_area():
		dst.blit_rect(src, Rect2i(r.position - p, r.size), r.position)

# --- Torsos ----------------------------------------------------------------------------------------

static func _torso(im: Image, kind: String, cx: float, cy: float, sq: int) -> void:
	var rx := 7.5 + sq * 0.6
	var ry := 6.0 - sq * 0.5
	var ix := int(cx)
	var iy := int(cy) + 1
	match kind:
		"militia":   # team tabard over a cream gambeson
			Px.shaded_ellipse(im, cx, cy, rx, ry, KEY, 1, 3, false, 0.6)
			C._rim(im, KEY[0])
			Px.rect(im, ix - 2, int(cy) - 5, 5, 1, P.CLOTH_CREAM[2])     # gambeson collar
			_belt(im, ix, iy, P.LEATHER[2], P.LEATHER[1])
			for y in range(iy + 2, int(cy + ry)):                         # tabard split below the belt
				Px.tint(im, ix + 2, y, KEY[0])
		"swordsman": # mail shirt (dotted rings on the lit mid-tone)
			Px.shaded_ellipse(im, cx, cy, rx, ry, P.METAL, 1, 3, false, 0.6)
			C._rim(im, P.METAL[0])
			var r := im.get_used_rect()
			for y in range(r.position.y, r.end.y):
				for x in range(r.position.x, r.end.x):
					if (y % 2 == 0) and ((x + y / 2) % 2 == 0) and im.get_pixel(x, y).is_equal_approx(P.METAL[2]):
						im.set_pixel(x, y, P.METAL[1])
			_belt(im, ix, iy, P.LEATHER[2], P.LEATHER[1])
		"archer":    # leather jerkin, cream shirt at the neck, quiver strap across the chest
			Px.shaded_ellipse(im, cx, cy, rx, ry, P.LEATHER, 1, 3, false, 0.6)
			C._rim(im, P.LEATHER[0])
			Px.rect(im, ix - 2, int(cy) - 5, 5, 1, P.CLOTH_CREAM[3])
			for k in 9:
				Px.tint(im, ix - 4 + k, int(cy) - 5 + k, P.LEATHER[0])
			_belt(im, ix, iy, P.LEATHER[1], P.LEATHER[0])
		"guard":     # plate cuirass: a bright ridge, a fauld lame below the belt, two big pauldrons
			Px.shaded_ellipse(im, cx, cy, rx + 1.5, ry + 0.5, P.METAL, 1, 3, false, 0.5)
			C._rim(im, P.METAL[0])
			for y in range(int(cy) - 4, iy - 1):
				Px.tint(im, ix + 2, y, P.METAL[4])
			_belt(im, ix, iy, P.LEATHER[2], P.LEATHER[1])
			for x in range(ix - 10, ix + 11):
				Px.tint(im, x, iy + 3, P.METAL[1])
			var pa := Px.img(CELL, CELL)
			for s: Vector2 in [Vector2(cx - 6.5, cy - 4.0), Vector2(cx + 5.0, cy - 4.5)]:
				Px.shaded_ellipse(pa, s.x, s.y, 4.2, 3.2, P.METAL, 1, 4, false, 0.4)
			for x in range(ix - 12, ix + 11):
				Px.tint(pa, x, int(cy) - 3, P.METAL[1])
			C._layer_on(im, pa)
		"rifleman":  # team coat with tails behind, cream crossbelts + brass plate, cream collar
			Px.poly(im, PackedVector2Array([Vector2(cx - 7.5, cy), Vector2(cx - 1.0, cy + 2.0),
				Vector2(cx - 3.0, cy + 7.5), Vector2(cx - 8.0, cy + 6.5)]), KEY[1])
			Px.shaded_ellipse(im, cx, cy, rx, ry, KEY, 1, 3, false, 0.6)
			C._rim(im, KEY[0])
			for k in 10:
				Px.tint(im, ix - 4 + k, int(cy) - 5 + k, P.CLOTH_CREAM[3])
				Px.tint(im, ix + 5 - k, int(cy) - 5 + k, P.CLOTH_CREAM[2])
			Px.rect(im, ix, int(cy) - 1, 2, 2, P.BRASS[2])
			Px.put(im, ix, int(cy) - 1, P.BRASS[3])
			Px.rect(im, ix - 2, int(cy) - 5, 5, 1, P.CLOTH_CREAM[3])
		"medic":     # cream tunic, big team cross, satchel strap down to a leather bag at the hip
			Px.shaded_ellipse(im, cx, cy, rx, ry, P.CLOTH_CREAM, 1, 3, false, 0.6)
			C._rim(im, P.CLOTH_CREAM[0])
			for k in 10:
				Px.tint(im, ix + 5 - k, int(cy) - 5 + k, P.LEATHER[1])
			# the cross sits 2 px lower than the first cut, so the coif's chin no longer hides its top arm (it read as a V)
			var ty := int(cy) + 2
			Px.rect(im, ix - 2, ty - 4, 3, 7, KEY[1])
			Px.rect(im, ix - 4, ty - 2, 7, 3, KEY[1])
			Px.rect(im, ix - 2, ty - 4, 2, 6, KEY[2])
			Px.rect(im, ix - 4, ty - 2, 6, 2, KEY[2])
			Px.rect(im, ix - 2, ty - 4, 2, 1, KEY[3])
			Px.rect(im, ix - 4, ty - 2, 2, 1, KEY[3])
			Px.rect(im, ix + 1, ty - 2, 1, 1, KEY[3])
			var bag := Px.img(CELL, CELL)
			Px.rect(bag, ix - 11, iy - 1, 6, 5, P.LEATHER[1])
			Px.rect(bag, ix - 11, iy - 1, 6, 2, P.LEATHER[2])
			Px.rect(bag, ix - 11, iy - 1, 5, 1, P.LEATHER[3])
			Px.put(bag, ix - 8, iy, P.BRASS[3])
			C._layer_on(im, bag)
		"bandit_sapper": # sooty canvas shirt, torn hem, patch, the keg strap over the shoulder, rope belt
			Px.shaded_ellipse(im, cx, cy, rx, ry, P.CANVAS, 0, 2, false, 0.6)
			var hem := int(cy + ry)
			for k in range(-6, 7, 4):
				Px.poly(im, PackedVector2Array([Vector2(ix + k - 1, hem - 1), Vector2(ix + k + 2, hem - 1),
					Vector2(ix + k + 0.5, hem + 2)]), P.CANVAS[0])
			C._rim(im, P.CANVAS[0])
			Px.rect(im, ix - 6, int(cy) - 2, 3, 3, P.DIRT[2])
			Px.put(im, ix - 6, int(cy) - 2, P.INK_SOFT)
			for k in 10:
				Px.tint(im, ix + 4 - k, int(cy) - 5 + k, P.ROPE[2])
				Px.tint(im, ix + 5 - k, int(cy) - 5 + k, P.ROPE[1])
			for p: Vector2i in [Vector2i(ix + 3, int(cy) + 2), Vector2i(ix + 4, int(cy) + 3), Vector2i(ix - 2, int(cy) - 3)]:
				Px.tint(im, p.x, p.y, P.STONE[2])
			_belt(im, ix, iy, P.ROPE[1], P.ROPE[0])
		"bandit_boss":   # studded leather, team sash, big brass buckle, a grey fur mantle over the shoulders
			Px.shaded_ellipse(im, cx, cy, rx + 2.0, ry + 1.0, P.LEATHER, 1, 3, false, 0.6)
			C._rim(im, P.LEATHER[0])
			for y: int in [int(cy) - 4, int(cy) - 1, int(cy) + 4]:
				for x in range(ix - 7, ix + 8, 4):
					Px.tint(im, x + (2 if y == int(cy) - 1 else 0), y, P.METAL[3])
			_belt(im, ix, iy, P.LEATHER[0], P.INK_SOFT)
			for k in 13:
				Px.tint(im, ix + 6 - k, int(cy) - 6 + k, KEY[3])
				Px.tint(im, ix + 6 - k, int(cy) - 5 + k, KEY[2])
				Px.tint(im, ix + 6 - k, int(cy) - 4 + k, KEY[1])
			Px.rect(im, ix - 8, iy + 1, 2, 5, KEY[1])                 # sash tails at the hip
			Px.rect(im, ix - 6, iy + 2, 2, 4, KEY[0])
			Px.rect(im, ix + 1, iy - 1, 4, 4, P.BRASS[1])             # big buckle
			Px.rect(im, ix + 1, iy - 1, 3, 3, P.BRASS[2])
			Px.rect(im, ix + 1, iy - 1, 3, 1, P.BRASS[3])
			Px.put(im, ix + 2, iy + 1, P.INK_SOFT)
			var m := Px.img(CELL, CELL)
			Px.shaded_ellipse(m, cx - 0.5, cy - 5.0, 11.0, 4.5, P.WOOL, 0, 2, false, 0.4)
			for k in range(-10, 10, 3):
				Px.poly(m, PackedVector2Array([Vector2(cx + k - 1.0, cy - 1.5), Vector2(cx + k + 2.0, cy - 1.5),
					Vector2(cx + k + 0.5, cy + 1.5)]), P.WOOL[0])
			for k in range(-9, 9, 4):
				Px.tint(m, ix + k, int(cy) - 7, P.WOOL[3])
			C._layer_on(im, m)
		_:           # bandit rags (thug, archer): patched, rope belt, torn zig-zag hem
			Px.shaded_ellipse(im, cx, cy, rx, ry, P.DIRT, 1, 3, false, 0.6)
			var hem := int(cy + ry)
			for k in range(-6, 7, 3):                                        # torn hem teeth
				Px.poly(im, PackedVector2Array([Vector2(ix + k - 1, hem - 1), Vector2(ix + k + 2, hem - 1),
					Vector2(ix + k + 0.5, hem + 2)]), P.DIRT[1])
			C._rim(im, P.DIRT[0])
			Px.rect(im, ix - 5, int(cy) - 3, 3, 3, P.CLOTH_CREAM[1])       # patch + stitches
			Px.put(im, ix - 5, int(cy) - 3, P.INK_SOFT)
			Px.put(im, ix - 3, int(cy) - 1, P.INK_SOFT)
			_belt(im, ix, iy, P.ROPE[1], P.ROPE[0])
			if kind == "bandit_archer":    # a second, leather patch low on the front
				Px.rect(im, ix - 1, iy + 2, 3, 2, P.LEATHER[2])
				Px.put(im, ix + 1, iy + 3, P.INK_SOFT)

static func _belt(im: Image, ix: int, iy: int, hi: Color, lo: Color) -> void:
	for x in range(ix - 9, ix + 10):
		Px.tint(im, x, iy, hi)
		Px.tint(im, x, iy + 1, lo)
	Px.rect(im, ix + 1, iy, 2, 2, P.BRASS[2])
	Px.rect(im, ix + 1, iy, 1, 1, P.BRASS[3])

# --- Heads: the 20x20 face is pasted at HEAD_P into a HEAD_W x HEAD_H canvas, so helms, crests, hats and horns
# --- can overhang it. Face centre (12.5, 16.5) in the canvas lands on (cx + 0.5, 23.5 + head bob); eyes at (15, 17).

static func _head(kind: String, blink: bool) -> Image:
	var big := Px.img(HEAD_W, HEAD_H)
	big.blit_rect(_face(kind, blink), Rect2i(0, 0, 20, 20), HEAD_P)
	match kind:
		"guard":
			_great_helm(big)
		"rifleman":
			_tricorn(big, blink)
		"medic":
			_coif(big, blink)
		"bandit_archer":
			_rag_hood(big, blink)
		"bandit_sapper":
			_bandana(big, blink)
		"bandit_boss":
			_horned_helm(big, blink)
	return big

## Great helm: flat top, eye slit, a T strip, breathing holes, rivets; a tall team crest fanned on top.
static func _great_helm(big: Image) -> void:
	big.fill(CLEAR)
	var crest := Px.img(HEAD_W, HEAD_H)
	Px.ellipse(crest, 12.0, 9.0, 6.8, 7.8, KEY[2])
	crest.fill_rect(Rect2i(0, 9, HEAD_W, HEAD_H - 9), CLEAR)
	C._shade_blob(crest, 10.0, 5.0, 8.0, 6.0, KEY, 1, 3, 0.45)
	for x: int in [8, 11, 14, 17]:
		for y in range(3, 9):
			Px.tint(crest, x, y, KEY[1])
	Px.paste(big, crest, 0, 0)
	var hm := Px.img(HEAD_W, HEAD_H)
	Px.poly(hm, PackedVector2Array([Vector2(5, 8), Vector2(20, 8), Vector2(21.5, 10.5), Vector2(21.5, 22),
		Vector2(19.5, 24), Vector2(5.5, 24), Vector2(3.5, 22), Vector2(3.5, 10.5)]), P.METAL[2])
	C._shade_blob(hm, 9.5, 11.5, 11.0, 12.0, P.METAL, 1, 3, 0.45)
	C._rim(hm, P.METAL[0])
	for x in range(4, 22):
		Px.tint(hm, x, 9, P.METAL[3])
		Px.tint(hm, x, 15, P.METAL[3])
	for x in range(12, 22):                    # eye slit
		Px.tint(hm, x, 16, P.INK)
		Px.tint(hm, x, 17, P.INK_SOFT)
	for y in range(18, 24):                    # the T strip down the face
		Px.tint(hm, 17, y, P.METAL[3])
		Px.tint(hm, 18, y, P.METAL[1])
	for p: Vector2i in [Vector2i(20, 19), Vector2i(20, 21)]:
		Px.tint(hm, p.x, p.y, P.INK_SOFT)
	for p: Vector2i in [Vector2i(6, 12), Vector2i(6, 19), Vector2i(10, 12)]:
		Px.tint(hm, p.x, p.y, P.METAL[4])
	C._layer_on(big, hm)

## Tricorn over a tied queue: dark felt, upturned front + back points, brass lace along the brim.
static func _tricorn(big: Image, blink: bool) -> void:
	Px.rect(big, 4, 14, 5, 5, P.HAIR[1])
	Px.rect(big, 4, 14, 2, 3, P.HAIR[0])
	C._seg(big, Vector2(5, 19), Vector2(3, 23), P.HAIR[1], 2)
	Px.rect(big, 4, 19, 2, 1, P.INK_SOFT)
	_brow_shadow(big, 12, 15)
	C._eyes(big, 15, 17, blink)
	Px.rect(big, 18, 19, 2, 1, P.SKIN[3].lerp(P.BERRY[3], 0.55))
	var hat := Px.img(HEAD_W, HEAD_H)
	Px.shaded_ellipse(hat, 12.5, 9.5, 6.0, 4.5, P.STONE, 0, 2, false, 0.35)
	hat.fill_rect(Rect2i(0, 10, HEAD_W, HEAD_H - 10), CLEAR)
	# cocked brim: the turned-up flaps fill up to the crown (a near-flat top with blunt corners, never horn tips)
	Px.poly(hat, PackedVector2Array([Vector2(2.0, 6.5), Vector2(7.0, 7.5), Vector2(12.5, 8.0), Vector2(18.0, 7.5),
		Vector2(23.0, 6.5), Vector2(23.0, 9.5), Vector2(19.5, 12.5), Vector2(12.5, 14.0), Vector2(5.5, 12.5),
		Vector2(2.0, 9.5)]), P.STONE[1])
	C._rim(hat, P.STONE[0])
	var lace := [Vector2(2.0, 6.5), Vector2(7.0, 7.5), Vector2(12.5, 8.0), Vector2(18.0, 7.5), Vector2(23.0, 6.5)]
	for k in 4:
		C._seg(hat, lace[k], lace[k + 1], P.BRASS[2], 1)
	C._layer_on(big, hat)

## Cream coif round the face with a team band across the brow.
static func _coif(big: Image, blink: bool) -> void:
	var hood := Px.img(HEAD_W, HEAD_H)
	Px.ellipse(hood, 11.5, 15.7, 8.8, 7.9, P.CLOTH_CREAM[2])
	C._shade_blob(hood, 11.0, 14.5, 9.5, 9.0, P.CLOTH_CREAM, 1, 3, 0.35)
	_cut_face(hood, 15.9, 18.1, 5.7, 5.3)
	for x in HEAD_W:
		Px.tint(hood, x, 11, KEY[2])
		Px.tint(hood, x, 12, KEY[1])
	C._layer_on(big, hood, P.CLOTH_CREAM[0])
	_brow_shadow(big, 12, 15)
	C._eyes(big, 15, 17, blink)
	Px.rect(big, 18, 19, 2, 1, P.SKIN[3].lerp(P.BERRY[3], 0.55))

## Bandit archer: a ragged grey hood (round, no point, tatters at the back hem, a patch), a big team kerchief.
static func _rag_hood(big: Image, blink: bool) -> void:
	var hood := Px.img(HEAD_W, HEAD_H)
	Px.ellipse(hood, 11.5, 15.9, 9.0, 8.1, P.GRAVEL[2])
	# a short cowl point flopped back and down (the archer's point stands long and straight; this one droops)
	Px.poly(hood, PackedVector2Array([Vector2(10.5, 8.0), Vector2(4.5, 4.0), Vector2(1.0, 6.5),
		Vector2(1.5, 10.5), Vector2(4.5, 13.0)]), P.GRAVEL[2])
	for t: Vector2 in [Vector2(3.5, 19.0), Vector2(6.0, 22.0), Vector2(9.5, 23.0)]:
		Px.poly(hood, PackedVector2Array([t + Vector2(-1.5, -1.5), t + Vector2(1.5, -1.0), t + Vector2(-1.0, 3.0)]),
			P.GRAVEL[2])
	C._shade_blob(hood, 10.5, 14.0, 9.5, 9.5, P.GRAVEL, 0, 2, 0.35)
	_cut_face(hood, 16.2, 18.0, 6.0, 5.6)
	Px.rect(hood, 6, 11, 3, 3, P.DIRT[2])
	Px.put(hood, 6, 11, P.INK_SOFT)
	Px.put(hood, 8, 13, P.INK_SOFT)
	Px.paste(big, hood, 0, 0)
	for y in range(19, 23):
		for x in range(10, 23):
			if _is_skin(big.get_pixel(x, y)):
				big.set_pixel(x, y, KEY[2] if y == 19 else KEY[1])
	Px.poly(big, PackedVector2Array([Vector2(12.5, 21.5), Vector2(19.5, 21.0), Vector2(14.5, 24.8)]), KEY[1])
	Px.rect(big, 14, 22, 2, 1, KEY[0])
	C._eyes(big, 15, 17, blink)
	Px.rect(big, 14, 15, 3, 1, P.INK)
	Px.put(big, 17, 16, P.INK)

## Sapper: a team bandana knotted at the back, soot on the cheek, stubble.
static func _bandana(big: Image, blink: bool) -> void:
	Px.rect(big, 4, 14, 4, 4, P.HAIR[1])
	Px.rect(big, 4, 14, 2, 2, P.HAIR[0])
	for p: Vector2i in [Vector2i(14, 21), Vector2i(16, 21), Vector2i(18, 21), Vector2i(15, 22), Vector2i(17, 22)]:
		Px.tint(big, p.x, p.y, P.SKIN[1])
	for p: Vector2i in [Vector2i(19, 19), Vector2i(18, 20), Vector2i(9, 20)]:
		Px.tint(big, p.x, p.y, P.STONE[2])
	_brow_shadow(big, 12, 15)
	C._eyes(big, 15, 17, blink)
	var b := Px.img(HEAD_W, HEAD_H)
	Px.shaded_ellipse(b, 12.0, 14.8, 8.5, 6.6, KEY, 1, 3, false, 0.4)
	b.fill_rect(Rect2i(0, 14, HEAD_W, HEAD_H - 14), CLEAR)
	Px.rect(b, 2, 11, 3, 3, KEY[2])
	C._seg(b, Vector2(3, 13), Vector2(0.5, 17.5), KEY[1], 2)
	C._seg(b, Vector2(3.5, 13.5), Vector2(3.0, 19.0), KEY[0], 1)
	C._layer_on(big, b)

## Boss: a steel dome with a nose guard and two big curving horns, a bushy beard, an angry brow.
static func _horned_helm(big: Image, blink: bool) -> void:
	var bd := Px.img(HEAD_W, HEAD_H)
	Px.poly(bd, PackedVector2Array([Vector2(9.5, 16.5), Vector2(12.0, 19.0), Vector2(17.0, 19.0), Vector2(21.5, 19.5),
		Vector2(21.5, 22.0), Vector2(18.5, 24.8), Vector2(12.5, 24.8), Vector2(9.0, 21.0)]), P.HAIR[1])
	C._shade_blob(bd, 13.0, 18.0, 9.0, 8.0, P.HAIR, 0, 2, 0.4)
	Px.rect(bd, 17, 21, 3, 1, P.INK_SOFT)
	C._layer_on(big, bd, P.HAIR[0])
	C._eyes(big, 15, 17, blink)
	Px.rect(big, 13, 15, 4, 1, P.INK)
	Px.put(big, 17, 16, P.INK)
	var hn := Px.img(HEAD_W, HEAD_H)
	for s: float in [-1.0, 1.0]:
		var o := 12.5 + s * 6.0
		C._seg(hn, Vector2(o, 11.5), Vector2(o + s * 3.5, 9.5), P.CANVAS[2], 3)
		C._seg(hn, Vector2(o + s * 3.5, 9.5), Vector2(o + s * 5.0, 6.0), P.CANVAS[2], 2)
		C._seg(hn, Vector2(o + s * 5.0, 6.0), Vector2(o + s * 5.5, 2.5), P.CANVAS[3], 1)
		C._seg(hn, Vector2(o, 10.5), Vector2(o + s * 3.5, 8.5), P.CANVAS[3], 1)
		C._seg(hn, Vector2(o, 12.5), Vector2(o + s * 3.0, 11.0), P.CANVAS[1], 1)
	C._layer_on(big, hn)
	var hm := Px.img(HEAD_W, HEAD_H)
	Px.shaded_ellipse(hm, 12.2, 15.0, 8.7, 7.4, P.METAL, 1, 3, false, 0.3)
	hm.fill_rect(Rect2i(0, 15, HEAD_W, HEAD_H - 15), CLEAR)
	for x in HEAD_W:
		Px.tint(hm, x, 13, P.METAL[3])
		Px.tint(hm, x, 14, P.METAL[1])
	Px.rect(hm, 16, 14, 2, 5, P.METAL[2])
	Px.rect(hm, 16, 14, 1, 5, P.METAL[3])
	Px.rect(hm, 8, 9, 2, 1, P.METAL[4])
	C._layer_on(big, hm)

## Clear an elliptical face opening out of a hood layer.
static func _cut_face(hood: Image, fx: float, fy: float, rx: float, ry: float) -> void:
	for y in hood.get_height():
		for x in hood.get_width():
			var dx: float = (x + 0.5 - fx) / rx
			var dy: float = (y + 0.5 - fy) / ry
			if dx * dx + dy * dy <= 1.0:
				hood.set_pixel(x, y, CLEAR)

static func _is_skin(k: Color) -> bool:
	for s: Color in P.SKIN:
		if k.is_equal_approx(s):
			return true
	return false

## The 20x20 face: skin + ear for everyone, then the original four kinds' hats and hair.
static func _face(kind: String, blink: bool) -> Image:
	var im := Px.img(20, 20)
	var cx := 9.5
	var cy := 11.5
	var ix := 9
	var iy := 11
	Px.shaded_ellipse(im, cx, cy, 8.0, 6.9, P.SKIN, 1, 3, false, 0.7)
	Px.rect(im, ix - 2, iy + 1, 2, 2, P.SKIN[2])          # ear
	Px.rect(im, ix - 1, iy + 2, 1, 1, P.SKIN[1])
	match kind:
		"militia":   # brimmed kettle hat over short hair: the brim is wider than the head
			Px.rect(im, ix - 8, iy - 2, 5, 5, P.HAIR[1])
			Px.rect(im, ix - 8, iy - 2, 2, 3, P.HAIR[0])
			var hm := Px.img(20, 20)
			Px.shaded_ellipse(hm, cx - 0.5, cy - 2.5, 6.6, 6.0, P.METAL, 1, 3, false, 0.35)
			hm.fill_rect(Rect2i(0, iy - 3, 20, 14), CLEAR)
			Px.paste(im, hm, 0, 0)
			Px.rect(im, 0, iy - 4, 20, 2, P.METAL[2])            # brim
			Px.rect(im, 1, iy - 4, 17, 1, P.METAL[3])
			Px.rect(im, 0, iy - 3, 20, 1, P.METAL[1])
			Px.rect(im, ix - 4, iy - 9, 2, 1, P.METAL[4])        # glint on the dome
			_brow_shadow(im, ix, iy - 2)
			C._eyes(im, ix + 3, iy + 1, blink)
			Px.rect(im, ix + 6, iy + 3, 2, 1, P.SKIN[3].lerp(P.BERRY[3], 0.55))
		"swordsman": # nasal helmet with a tall team crest sweeping back
			var crest := PackedVector2Array([Vector2(cx + 1.5, cy - 6), Vector2(cx + 2.0, cy - 10.5),
				Vector2(cx - 1.5, cy - 12.5), Vector2(cx - 7.0, cy - 12.0), Vector2(cx - 9.5, cy - 9.0),
				Vector2(cx - 9.5, cy - 4.5), Vector2(cx - 6.5, cy - 6.5), Vector2(cx - 2, cy - 5)])
			Px.poly(im, crest, KEY[2])
			C._seg(im, Vector2(cx - 6, cy - 11), Vector2(cx, cy - 11), KEY[3], 1)
			C._seg(im, Vector2(cx - 8, cy - 7), Vector2(cx - 5, cy - 7), KEY[1], 2)
			Px.put(im, int(cx - 9), int(cy - 5), KEY[0])
			var hm := Px.img(20, 20)
			Px.shaded_ellipse(hm, cx - 0.4, cy - 0.6, 8.7, 7.5, P.METAL, 1, 3, false, 0.3)
			hm.fill_rect(Rect2i(ix, iy - 1, 12, 12), CLEAR)
			hm.fill_rect(Rect2i(0, iy + 4, 20, 10), CLEAR)
			Px.paste(im, hm, 0, 0)
			Px.rect(im, ix - 4, iy - 6, 2, 1, P.METAL[4])
			Px.rect(im, ix - 8, iy - 2, 18, 1, P.METAL[3])
			Px.rect(im, ix, iy - 1, 9, 1, P.METAL[1])
			_brow_shadow(im, ix, iy)
			Px.rect(im, ix - 1, iy - 1, 1, 5, P.METAL[1])
			C._eyes(im, ix + 3, iy + 1, blink)
			Px.rect(im, ix + 4, iy - 1, 2, 3, P.METAL[2])        # nose guard
			Px.rect(im, ix + 4, iy - 1, 1, 3, P.METAL[3])
		"archer":    # team hood with a long point trailing back, face in shadow under the cowl
			var hood := Px.img(20, 20)
			Px.ellipse(hood, cx - 1.0, cy - 0.3, 8.9, 8.0, KEY[2])
			Px.poly(hood, PackedVector2Array([Vector2(cx - 3, cy - 7), Vector2(cx - 9.6, cy - 11.4),
				Vector2(cx - 8.5, cy - 2)]), KEY[2])
			C._shade_blob(hood, cx - 1.5, cy - 1.5, 9.5, 9.0, KEY, 0, 3, 0.35)
			for y in 20:                                          # face opening
				for x in 20:
					var dx := (x + 0.5 - (cx + 3.6)) / 5.4
					var dy := (y + 0.5 - (cy + 1.6)) / 5.0
					if dx * dx + dy * dy <= 1.0:
						hood.set_pixel(x, y, CLEAR)
			Px.paste(im, hood, 0, 0)
			_brow_shadow(im, ix, iy - 2)
			_brow_shadow(im, ix, iy - 1)
			C._eyes(im, ix + 3, iy + 1, blink)
			Px.rect(im, ix + 6, iy + 3, 2, 1, P.SKIN[3].lerp(P.BERRY[3], 0.55))
		"bandit_thug": # spiky wild hair, scowl, rag mask over the mouth with knot tails behind
			var hair := Px.img(20, 20)
			Px.shaded_ellipse(hair, cx - 1.0, cy - 1.5, 8.8, 7.0, P.HAIR, 0, 2, false, 0.35)
			for s: Array in [[cx - 7, cy - 6, -1.0], [cx - 3, cy - 8, -0.4], [cx + 1, cy - 8, 0.2], [cx - 9, cy - 2, -1.3]]:
				var b := Vector2(s[0], s[1])
				var u := Vector2(s[2], -1.0).normalized()
				Px.poly(hair, PackedVector2Array([b - u.orthogonal() * 2.0, b + u * 4.5, b + u.orthogonal() * 2.0]),
					P.HAIR[1])
			hair.fill_rect(Rect2i(ix - 1, iy - 2, 13, 13), CLEAR)
			hair.fill_rect(Rect2i(0, iy + 5, 20, 10), CLEAR)
			hair.fill_rect(Rect2i(ix - 2, iy + 1, 2, 2), CLEAR)
			Px.paste(im, hair, 0, 0)
			Px.rect(im, ix - 4, iy - 6, 3, 1, P.HAIR[3])
			C._eyes(im, ix + 3, iy + 1, blink)
			Px.rect(im, ix + 2, iy - 1, 3, 1, P.INK)              # angry brow
			Px.rect(im, ix + 5, iy - 1 + 1, 1, 1, P.INK)
			Px.rect(im, ix + 1, iy + 4, 10, 3, KEY[1])    # team rag mask
			Px.rect(im, ix + 1, iy + 4, 10, 1, KEY[2])
			Px.rect(im, ix - 6, iy + 4, 3, 1, KEY[1])     # knot tails
			Px.rect(im, ix - 8, iy + 5, 3, 1, KEY[0])
	return im

static func _brow_shadow(im: Image, ix: int, y: int) -> void:
	for x in range(ix - 1, ix + 9):
		var k := im.get_pixel(x, y)
		if k.is_equal_approx(P.SKIN[3]) or k.is_equal_approx(P.SKIN[2]):
			im.set_pixel(x, y, P.SKIN[1])

# --- Gear --------------------------------------------------------------------------------------------

## Spear in hand `h`, pointing `deg`; `back` px of shaft behind the hand, 33 - back in front (incl. the head).
static func _spear(im: Image, h: Vector2, deg: float, back: float) -> void:
	var u := Vector2.from_angle(deg_to_rad(deg))
	var v := u.orthogonal()
	var front := 33.0 - back
	var b := h + u * (front - 5.0)
	C._seg(im, h - u * back, b, P.WOOD[2], 1)
	C._seg(im, h - u * back, h - u * (back - 2.0), P.WOOD[1], 1)       # butt cap
	var leaf := PackedVector2Array([b - u * 0.5, b + u * 2.0 + v * 1.7, b + u * 5.0, b + u * 2.0 - v * 1.7])
	Px.poly(im, leaf, P.METAL[3])
	C._seg(im, b + u * 1.0, b + u * 4.0, P.METAL[4], 1)
	Px.put(im, roundi(b.x), roundi(b.y), P.BRASS[2])                     # binding

## Bow gripped at `h`: limbs along `a`, belly toward the archer (-f); `bend` = how far the tips pull back.
static func _bow(im: Image, h: Vector2, a: Vector2, f: Vector2, bend: float, drawn: bool) -> void:
	var half := 7.0 if drawn else 8.0
	var prev := h + a * -half - f * bend
	for k in range(1, 17):
		var t := -1.0 + k / 8.0
		var p := h + a * (half * t) - f * (bend * t * t)
		C._seg(im, prev, p, P.WOOD[2], 2)
		prev = p
	for k in range(-6, 7):
		var t := k / 8.0
		var p := h + a * (half * t) - f * (bend * t * t) + f * 0.6
		Px.put(im, roundi(p.x), roundi(p.y), P.WOOD[3])
	for s: float in [-1.0, 1.0]:
		var tip := h + a * (half * s) - f * bend
		Px.put(im, roundi(tip.x), roundi(tip.y), P.BRASS[3])

static func _arrow(im: Image, nock: Vector2, head: Vector2) -> void:
	C._seg(im, nock, head, P.PLANK[3], 1)
	var u := (head - nock).normalized()
	var v := u.orthogonal()
	Px.poly(im, PackedVector2Array([head + u * 3.0, head - v * 1.6, head + v * 1.6]), P.METAL[3])
	C._seg(im, nock + u * 1.0 - v * 1.0, nock + u * 3.0 - v * 1.0, P.WHITE, 1)    # fletching
	C._seg(im, nock + u * 1.0 + v * 1.0, nock + u * 3.0 + v * 1.0, P.WHITE, 1)

static func _quiver(im: Image, cx: float, cy: float) -> void:
	var a := Vector2(cx - 5.0, cy + 3.0)
	var b := Vector2(cx - 9.0, cy - 8.0)
	C._seg(im, a, b, P.LEATHER[1], 3)
	C._seg(im, a + Vector2(-1, 0), b + Vector2(-1, 0), P.LEATHER[2], 1)
	C._seg(im, b + Vector2(-1, 0), b + Vector2(2, 1), P.LEATHER[0], 1)             # rim
	for k in 3:                                                                  # fletchings
		var f := b + Vector2(-1.5 + k * 1.6, -1.5 - (k % 2))
		Px.rect(im, roundi(f.x), roundi(f.y) - 2, 1, 3, P.WHITE if k != 1 else P.CLOTH_CREAM[2])

## Heater shield centred on `s`: team face, brass rim, steel boss.
static func _shield(im: Image, s: Vector2) -> void:
	var pts := PackedVector2Array([s + Vector2(-5, -6.5), s + Vector2(5, -6.5), s + Vector2(5, 1),
		s + Vector2(2.5, 5), s + Vector2(0, 7), s + Vector2(-2.5, 5), s + Vector2(-5, 1)])
	var L := Px.img(CELL, CELL)
	Px.poly(L, pts, KEY[2])
	C._shade_blob(L, s.x - 1.5, s.y - 2.0, 7.0, 9.0, KEY, 1, 3, 0.55)
	var d := L.duplicate() as Image
	var r := L.get_used_rect()
	for y in range(r.position.y, r.end.y):
		for x in range(r.position.x, r.end.x):
			if d.get_pixel(x, y).a < 0.5:
				continue
			var rgt := Px.get_a(d, x + 1, y) < 0.5 or Px.get_a(d, x, y + 1) < 0.5
			var lft := Px.get_a(d, x - 1, y) < 0.5 or Px.get_a(d, x, y - 1) < 0.5
			if rgt:
				L.set_pixel(x, y, P.BRASS[1])
			elif lft:
				L.set_pixel(x, y, P.BRASS[3])
	var bx := roundi(s.x) - 1
	var byy := roundi(s.y) - 2
	Px.rect(L, bx, byy, 3, 3, P.METAL[2])
	Px.put(L, bx, byy, P.METAL[4])
	Px.put(L, bx + 2, byy + 2, P.METAL[1])
	Px.paste(im, L, 0, 0)

## Knobbed club: handle in hand `h`, studded head out along `deg`.
static func _club(im: Image, h: Vector2, deg: float) -> void:
	var u := Vector2.from_angle(deg_to_rad(deg))
	var v := u.orthogonal()
	C._seg(im, h - u * 2.0, h + u * 7.0, P.WOOD[1], 2)
	var k := h + u * 9.5
	Px.shaded_ellipse(im, k.x, k.y, 3.4, 3.4, P.WOOD, 1, 4, false, 0.5)
	for d: Vector2 in [u, v, -v, (u + v).normalized(), (u - v).normalized()]:
		var p := k + d * 4.2
		Px.put(im, roundi(p.x), roundi(p.y), P.METAL[3])
	var g := k + Vector2(-1.2, -1.2)
	Px.put(im, roundi(g.x), roundi(g.y), P.WOOD[4])

## Flanged mace: haft in hand `h`, steel ball head out along `deg`, a spike on the end.
static func _mace(im: Image, h: Vector2, deg: float) -> void:
	var u := Vector2.from_angle(deg_to_rad(deg))
	var v := u.orthogonal()
	C._seg(im, h - u * 2.0, h + u * 7.0, P.WOOD[1], 2)
	var pm := h - u * 2.5
	Px.put(im, roundi(pm.x), roundi(pm.y), P.METAL[2])
	var k := h + u * 9.0
	C._seg(im, k + u * 2.0, k + u * 4.5, P.METAL[3], 1)
	Px.shaded_ellipse(im, k.x, k.y, 2.8, 2.8, P.METAL, 1, 3, false, 0.5)
	for d: Vector2 in [v, -v, (u + v).normalized(), (u - v).normalized()]:
		var p := k + d * 3.4
		Px.put(im, roundi(p.x), roundi(p.y), P.METAL[3])
	Px.put(im, roundi(k.x) - 1, roundi(k.y) - 1, P.METAL[4])

## Tall team tower shield centred on `s`, half-size hw x hh: steel edge, boss and four corner rivets.
static func _tower(im: Image, s: Vector2, hw: float, hh: float) -> void:
	var L := Px.img(CELL, CELL)
	var pts := PackedVector2Array()
	for o: Vector2 in [Vector2(-hw, -hh + 1.5), Vector2(-hw + 1.5, -hh), Vector2(hw - 1.5, -hh), Vector2(hw, -hh + 1.5),
			Vector2(hw, hh - 2.5), Vector2(hw - 2.5, hh), Vector2(-hw + 2.5, hh), Vector2(-hw, hh - 2.5)]:
		pts.append(s + o)
	Px.poly(L, pts, KEY[2])
	C._shade_blob(L, s.x - 2.0, s.y - 3.0, hw * 1.4, hh * 1.2, KEY, 1, 3, 0.55)
	var d := L.duplicate() as Image
	var r := L.get_used_rect()
	for y in range(r.position.y, r.end.y):
		for x in range(r.position.x, r.end.x):
			if d.get_pixel(x, y).a < 0.5:
				continue
			var rgt := Px.get_a(d, x + 1, y) < 0.5 or Px.get_a(d, x, y + 1) < 0.5
			var lft := Px.get_a(d, x - 1, y) < 0.5 or Px.get_a(d, x, y - 1) < 0.5
			if rgt:
				L.set_pixel(x, y, P.METAL[1])
			elif lft:
				L.set_pixel(x, y, P.METAL[3])
	var bx := roundi(s.x) - 1
	var byy := roundi(s.y) - 1
	Px.rect(L, bx, byy, 3, 3, P.METAL[2])
	Px.put(L, bx, byy, P.METAL[4])
	Px.put(L, bx + 2, byy + 2, P.METAL[1])
	for o: Vector2 in [Vector2(-hw + 2.0, -hh + 2.0), Vector2(hw - 2.0, -hh + 2.0), Vector2(-hw + 2.0, hh - 3.0),
			Vector2(hw - 2.0, hh - 3.0)]:
		var p := s + o
		Px.put(L, roundi(p.x), roundi(p.y), P.METAL[4])
	Px.paste(im, L, 0, 0)

## Medic's staff from foot `a` to the brass-capped head `b`, a team ribbon tied under the cap.
static func _staff(im: Image, a: Vector2, b: Vector2) -> void:
	C._seg(im, a, b, P.WOOD[2], 2)
	C._seg(im, a, b, P.WOOD[3], 1)
	Px.rect(im, roundi(b.x) - 1, roundi(b.y) - 1, 3, 2, P.BRASS[2])
	Px.put(im, roundi(b.x) - 1, roundi(b.y) - 1, P.BRASS[3])
	var d := (b - a).normalized()
	var r0 := b - d * 2.5
	C._seg(im, r0, r0 + Vector2(-3.0, 2.0), KEY[2], 1)
	C._seg(im, r0 - d, r0 - d + Vector2(-2.5, 3.0), KEY[1], 1)

## Musket with bayonet: hand `h` at the wrist of the stock, barrel out along `deg`.
static func _musket(im: Image, h: Vector2, deg: float) -> void:
	var u := Vector2.from_angle(deg_to_rad(deg))
	var v := u.orthogonal()
	Px.poly(im, PackedVector2Array([h - u * 6.5 + v * 1.0, h - u * 6.5 - v * 2.5, h - u * 1.0 - v * 1.0,
		h + u * 0.5 - v * 0.5, h + u * 0.5 + v * 1.0]), P.WOOD[2])
	C._seg(im, h - u * 5.5 - v * 1.5, h - u * 1.5 - v * 0.5, P.WOOD[1], 1)
	C._seg(im, h - u * 6.5 + v * 1.0, h - u * 6.5 - v * 2.5, P.BRASS[2], 1)
	C._seg(im, h, h + u * 10.0, P.WOOD[2], 2)
	C._seg(im, h + u * 1.0 + v * 1.0, h + u * 14.0 + v * 1.0, P.METAL[2], 1)
	C._seg(im, h + u * 4.0 + v * 1.0, h + u * 12.0 + v * 1.0, P.METAL[3], 1)
	var lk := h + u * 1.5 + v * 1.5
	Px.put(im, roundi(lk.x), roundi(lk.y), P.METAL[3])
	var hm := h + u * 0.5 + v * 2.5
	Px.put(im, roundi(hm.x), roundi(hm.y), P.METAL[1])
	C._seg(im, h + u * 14.0 + v * 1.0, h + u * 19.5 + v * 1.0, P.METAL[3], 1)
	var tp := h + u * 19.5 + v * 1.0
	Px.put(im, roundi(tp.x), roundi(tp.y), P.METAL[4])

## Short crude bow held at `h`: limbs along +-`a`, tips bent back toward -`f` by `bend`; knotty wood,
## a rag grip, cord-bound tips.
static func _crude_bow(im: Image, h: Vector2, a: Vector2, f: Vector2, bend: float, drawn: bool) -> void:
	var half := 5.5 if drawn else 6.0
	for sg: float in [-1.0, 1.0]:
		var prev := h
		for i in range(1, 7):
			var t := float(i) / 6.0
			var p := h + a * (half * t * sg) - f * (bend * t * t)
			C._seg(im, prev, p, P.WOOD[1], 2)
			C._seg(im, prev, p, P.WOOD[2], 1)
			prev = p
		Px.put(im, roundi(prev.x), roundi(prev.y), P.ROPE[1])
	var kn := h - a * (half * 0.5) - f * (bend * 0.25)
	Px.put(im, roundi(kn.x), roundi(kn.y), P.WOOD[0])
	Px.rect(im, roundi(h.x) - 1, roundi(h.y) - 1, 2, 3, P.CANVAS[2])

## Bow string (+ release streaks on draw 3). The bow's limb axis is `a` and its facing `f`; the
## army archer's upright longbow uses the defaults, the bandit's canted crude bow passes its own.
static func _bow_string(im: Image, fh: Vector2, bh: Vector2, draw: int, a: Vector2 = Vector2(0, 1),
		f: Vector2 = Vector2(1, 0), crude: bool = false) -> void:
	var bend := 5.0 if draw == 2 else 3.0
	var half := 7.0 if draw == 2 else 8.0
	if crude:
		bend = 4.0 if draw == 2 else 2.5
		half = 5.5 if draw == 2 else 6.0
	var top := fh - a * half - f * bend
	var bot := fh + a * half - f * bend
	var s: Color = P.ROPE[2] if crude else P.CLOTH_CREAM[3]
	if draw == 2:
		C._fx_seg(im, top, bh, s)
		C._fx_seg(im, bh, bot, s)
	else:
		var off := f * (1.0 if draw == 3 else 0.0)
		C._fx_seg(im, top + off, bot + off, s)
	if draw == 3:
		for k in 2:
			C._fx_seg(im, Vector2(fh.x + 5 + k * 3, fh.y - 1 + k * 2), Vector2(fh.x + 13 + k * 3, fh.y - 1 + k * 2), P.WHITE)

## Pickaxe: haft in hand `h`, the curved steel head across its top, `deg` along the haft.
static func _pick(im: Image, h: Vector2, deg: float) -> void:
	var u := Vector2.from_angle(deg_to_rad(deg))
	var v := u.orthogonal()
	C._seg(im, h - u * 2.0, h + u * 8.0, P.WOOD[2], 2)
	C._seg(im, h - u * 2.0, h + u * 8.0, P.WOOD[3], 1)
	var k := h + u * 8.5
	for sg: float in [-1.0, 1.0]:
		var t := k + v * (4.5 * sg) - u * 1.5
		C._seg(im, k, t, P.METAL[2], 2)
		Px.put(im, roundi(t.x), roundi(t.y), P.METAL[4])
	C._seg(im, k + u * 0.5 + v * 3.0, k + u * 0.5 - v * 3.0, P.METAL[3], 1)
	Px.put(im, roundi(k.x), roundi(k.y), P.METAL[1])

## Powder keg slung on the back, centre `p`: flat-ended barrel, staves, two iron hoops, fuse out the top.
static func _keg(im: Image, p: Vector2) -> void:
	var L := Px.img(CELL, CELL)
	Px.shaded_ellipse(L, p.x, p.y, 4.5, 6.5, P.WOOD, 1, 3, false, 0.5)
	var iy := roundi(p.y)
	var ix := roundi(p.x)
	L.fill_rect(Rect2i(0, 0, CELL, iy - 5), CLEAR)
	L.fill_rect(Rect2i(0, iy + 6, CELL, CELL - iy - 6), CLEAR)
	for y in range(iy - 5, iy + 6):
		Px.tint(L, ix - 2, y, P.WOOD[1])
		Px.tint(L, ix + 1, y, P.WOOD[1])
	for y: int in [iy - 3, iy + 3]:
		for x in range(ix - 5, ix + 6):
			Px.tint(L, x, y, P.METAL[2] if x < ix else P.METAL[1])
	for x in range(ix - 5, ix + 6):
		Px.tint(L, x, iy - 5, P.WOOD[3])
	C._seg(L, p + Vector2(0, -5), p + Vector2(-1, -8), P.ROPE[0], 1)
	C._seg(L, p + Vector2(-1, -8), p + KEG_FUSE, P.ROPE[0], 1)
	Px.paste(im, L, 0, 0)

## Boss's great axe: haft with the hand `h` low on it, a big bearded blade on the -v side near the top,
## a back spike and a top spike; `s` scales the head.
static func _great_axe(im: Image, h: Vector2, deg: float, s: float) -> void:
	var u := Vector2.from_angle(deg_to_rad(deg))
	var v := u.orthogonal()
	C._seg(im, h - u * 4.0, h + u * 15.0, P.WOOD[1], 2)
	C._seg(im, h - u * 4.0, h + u * 15.0, P.WOOD[2], 1)
	C._seg(im, h - u * 1.5, h + u * 1.5, P.LEATHER[2], 2)
	var pm := h - u * 4.5
	Px.put(im, roundi(pm.x), roundi(pm.y), P.BRASS[2])
	var B := Px.img(CELL, CELL)
	var bl := PackedVector2Array()
	for o: Vector2 in [u * 8.0 - v * 1.0, u * 6.0 - v * 5.0, u * 8.5 - v * 7.5, u * 12.0 - v * 8.0,
			u * 15.5 - v * 7.0, u * 17.0 - v * 4.5, u * 15.0 - v * 1.0]:
		bl.append(h + o * s)
	Px.poly(B, bl, P.METAL[2])
	Px.poly(B, PackedVector2Array([h + (u * 10.0 + v * 1.0) * s, h + (u * 11.5 + v * 3.5) * s,
		h + (u * 13.0 + v * 1.0) * s]), P.METAL[2])
	var bc := h + (u * 11.0 - v * 4.5) * s
	C._shade_blob(B, bc.x - 2.0, bc.y - 2.0, 7.0, 7.0, P.METAL, 1, 3, 0.45)
	C._seg(B, h + (u * 8.5 - v * 7.5) * s, h + (u * 12.0 - v * 8.0) * s, P.METAL[4], 1)
	C._seg(B, h + (u * 12.0 - v * 8.0) * s, h + (u * 15.5 - v * 7.0) * s, P.METAL[4], 1)
	C._seg(B, h + u * 15.0 * s, h + u * 17.0 * s, P.METAL[3], 1)
	Px.paste(im, B, 0, 0)

## Three loose arrows stuffed through the back of the belt, fletching up behind the shoulder.
static func _belt_arrows(im: Image, cx: float, cy: float) -> void:
	var base := Vector2(cx - 4.0, cy + 3.0)
	for t: Vector2 in [Vector2(cx - 12.0, cy - 7.0), Vector2(cx - 9.5, cy - 8.5), Vector2(cx - 13.5, cy - 3.5)]:
		C._seg(im, base, t, P.PLANK[3], 1)
		var d := (t - base).normalized()
		var n := d.orthogonal()
		for j: float in [1.0, 2.0]:
			var p := t - d * j
			Px.put(im, roundi(p.x + n.x), roundi(p.y + n.y), P.WHITE)
			Px.put(im, roundi(p.x - n.x), roundi(p.y - n.y), P.CANVAS[2])

## A rolled bandage in the hand, a strip unrolling forward.
static func _bandage(im: Image, fh: Vector2) -> void:
	Px.shaded_ellipse(im, fh.x + 1.5, fh.y, 1.8, 1.8, P.CLOTH_CREAM, 2, 3, false, 0.5)
	C._seg(im, fh + Vector2(2, 1), fh + Vector2(6, 3), P.CLOTH_CREAM[3], 1)
	C._seg(im, fh + Vector2(6, 3), fh + Vector2(8, 2), P.WHITE, 1)

# --- Effects (drawn after the ink pass, mostly onto empty pixels) ----------------------------------------

## Muzzle flash at `m` firing along `u`: white-hot core, a long flame tongue forward, short side spits.
static func _muzzle_flash(im: Image, m: Vector2, u: Vector2) -> void:
	var v := u.orthogonal()
	var mx := roundi(m.x)
	var my := roundi(m.y)
	for dy in range(-1, 2):
		for dx in range(-1, 2):
			C._fx_put(im, mx + dx, my + dy, P.FIRE[4])
	Px.put(im, mx, my, P.WHITE)
	var cols := [P.WHITE, P.FIRE[4], P.FIRE[4], P.FIRE[3], P.FIRE[3], P.FIRE[2], P.FIRE[2]]
	for o: float in [-1.0, 0.0, 1.0]:
		var n := 7 if o == 0.0 else 5
		for i in n:
			var p := m + u * float(i + 1) + v * o
			var c: Color = cols[mini(i + (0 if o == 0.0 else 2), 6)]
			C._fx_put(im, roundi(p.x), roundi(p.y), c)
	for sg: float in [-1.0, 1.0]:
		for i in 3:
			var p := m + v * (sg * float(i + 2))
			C._fx_put(im, roundi(p.x), roundi(p.y), P.FIRE[4] if i == 0 else P.FIRE[3])
		for i in 2:
			var p := m + (u + v * sg) * float(i + 1)
			C._fx_put(im, roundi(p.x), roundi(p.y), P.FIRE[3])

## Gun smoke after the shot: three soft grey puffs rising off the muzzle `m`, round the sprite.
static func _smoke(im: Image, m: Vector2) -> void:
	var S := Px.img(CELL, CELL)
	for pf: Vector3 in [Vector3(m.x + 2.0, m.y - 2.0, 2.6), Vector3(m.x - 2.0, m.y - 5.0, 2.4),
			Vector3(m.x + 4.0, m.y - 6.5, 1.8)]:
		Px.ellipse(S, pf.x, pf.y, pf.z, pf.z, P.WOOL[2])
	C._shade_blob(S, m.x - 1.0, m.y - 6.0, 6.0, 5.0, P.WOOL, 1, 3, 0.4)
	Px.outline(S, P.WOOL[0])
	_fx_layer(im, S)

## Copy a whole effect layer onto the empty pixels of `im`.
static func _fx_layer(im: Image, S: Image) -> void:
	var r := S.get_used_rect()
	for y in range(r.position.y, r.end.y):
		for x in range(r.position.x, r.end.x):
			var k := S.get_pixel(x, y)
			if k.a > 0.5:
				C._fx_put(im, x, y, k)

## Healing sparkles round the hand: white-centred yellow plus-stars, rising and shrinking by `stage`.
static func _sparkles(im: Image, fh: Vector2, stage: int) -> void:
	var pts: Array = []
	match stage:
		1:
			pts = [Vector3(2, -4, 2)]
		2:
			pts = [Vector3(6, -6, 2), Vector3(9, -1, 1), Vector3(5, 3, 1)]
		3:
			pts = [Vector3(4, -9, 1), Vector3(8, -6, 2), Vector3(10, -11, 1), Vector3(12, -3, 1)]
	for st: Vector3 in pts:
		var cx := roundi(fh.x + st.x)
		var cy := roundi(fh.y + st.y)
		for i in range(1, int(st.z) + 1):
			for d: Vector2i in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
				Px.put(im, cx + d.x * i, cy + d.y * i, P.FLOWER[0] if i == 1 else P.FIRE[3])
		Px.put(im, cx, cy, P.WHITE)

## Fizzing fuse spark at `p` (the fuse tip), flickering between a + and an x shape by frame `fi`.
static func _fuse_spark(im: Image, p: Vector2, fi: int) -> void:
	var cx := roundi(p.x)
	var cy := roundi(p.y)
	var dirs: Array = [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]
	if fi % 2 == 1:
		dirs = [Vector2i(1, 1), Vector2i(-1, -1), Vector2i(1, -1), Vector2i(-1, 1)]
	for d: Vector2i in dirs:
		Px.put(im, cx + d.x, cy + d.y, P.FIRE[4])
		C._fx_put(im, cx + d.x * 2, cy + d.y * 2, P.FIRE[3])
	Px.put(im, cx, cy, P.WHITE)
	C._fx_put(im, cx - 2 + fi % 3, cy - 3, P.FIRE[2])

# --- Down (killed / knocked out): lying on the back, weapon dropped -----------------------------------

static func _down(kind: String, blink_head: Image) -> Image:
	var im := Px.img(CELL, CELL)
	var sleeve := _sleeves(kind)
	var legs := _legs(kind)
	var L := Px.img(CELL, CELL)
	match kind:     # dropped gear, on the ground behind the body
		"militia":
			_spear(L, Vector2(16, 41), -4.0, 9.0)
		"swordsman":
			C._tool(L, "sword", Vector2(8, 40), 8.0)
		"archer":
			_bow(L, Vector2(26, 42), Vector2(1, 0), Vector2(0, 1), 2.5, false)
		"guard":
			_mace(L, Vector2(14, 41), 190.0)
		"rifleman":
			_musket(L, Vector2(25, 41), -3.0)
		"medic":
			_staff(L, Vector2(4, 42), Vector2(41, 41))
		"bandit_archer":
			_crude_bow(L, Vector2(30, 42), Vector2(1, 0), Vector2(0, 1), 2.0, false)
		"bandit_sapper":
			_pick(L, Vector2(13, 42), 190.0)
			_keg(L, Vector2(43, 37))
		"bandit_boss":
			_great_axe(L, Vector2(45, 31), 175.0, 1.0)
		_:
			_club(L, Vector2(30, 41), 16.0)
	C._layer_on(im, L)
	# far arm flung up behind the head
	L = Px.img(CELL, CELL)
	C._arm(L, Vector2(20, 34), Vector2(15, 30), sleeve[0], P.SKIN[1], P.SKIN[2])
	C._layer_on(im, L)
	# legs stretched out to the right, boots up
	L = Px.img(CELL, CELL)
	Px.rect(L, 27, 34, 9, 3, legs[0])
	Px.rect(L, 35, 31, 2, 4, legs[0])
	C._layer_on(im, L)
	L = Px.img(CELL, CELL)
	Px.rect(L, 27, 37, 10, 3, legs[1])
	Px.rect(L, 27, 37, 10, 1, legs[2])
	Px.rect(L, 36, 34, 3, 5, legs[1])
	Px.rect(L, 36, 34, 1, 4, legs[2])
	C._layer_on(im, L)
	# torso on its back (the kind's colours; team tabard stays visible)
	L = Px.img(CELL, CELL)
	match kind:
		"militia":
			Px.shaded_ellipse(L, 23.0, 36.0, 6.5, 4.6, KEY, 1, 3, false, 0.6)
			C._rim(L, KEY[0])
		"swordsman":
			Px.shaded_ellipse(L, 23.0, 36.0, 6.5, 4.6, P.METAL, 1, 3, false, 0.6)
			C._rim(L, P.METAL[0])
		"archer":
			Px.shaded_ellipse(L, 23.0, 36.0, 6.5, 4.6, P.LEATHER, 1, 3, false, 0.6)
			C._rim(L, P.LEATHER[0])
		"guard":
			Px.shaded_ellipse(L, 23.0, 36.0, 7.5, 5.0, P.METAL, 1, 3, false, 0.5)
			C._rim(L, P.METAL[0])
		"rifleman":
			Px.shaded_ellipse(L, 23.0, 36.0, 6.5, 4.6, KEY, 1, 3, false, 0.6)
			C._rim(L, KEY[0])
			for k in 8:
				Px.tint(L, 19 + k, 33 + k, P.CLOTH_CREAM[3])
		"medic":
			Px.shaded_ellipse(L, 23.0, 36.0, 6.5, 4.6, P.CLOTH_CREAM, 1, 3, false, 0.6)
			C._rim(L, P.CLOTH_CREAM[0])
			Px.rect(L, 20, 35, 6, 2, KEY[2])
			Px.rect(L, 22, 33, 2, 6, KEY[2])
			Px.rect(L, 22, 33, 1, 1, KEY[3])
			Px.rect(L, 20, 36, 2, 1, KEY[1])
		"bandit_sapper":
			Px.shaded_ellipse(L, 23.0, 36.0, 6.5, 4.6, P.CANVAS, 0, 2, false, 0.6)
			C._rim(L, P.CANVAS[0])
		"bandit_boss":
			Px.shaded_ellipse(L, 23.0, 36.0, 7.5, 5.2, P.LEATHER, 1, 3, false, 0.6)
			C._rim(L, P.LEATHER[0])
			for k in 9:
				Px.tint(L, 18 + k, 32 + k, KEY[2])
				Px.tint(L, 19 + k, 32 + k, KEY[1])
		_:
			Px.shaded_ellipse(L, 23.0, 36.0, 6.5, 4.6, P.DIRT, 1, 3, false, 0.6)
			C._rim(L, P.DIRT[0])
	for y in range(32, 41):
		Px.tint(L, 27, y, P.LEATHER[2])
		Px.tint(L, 28, y, P.LEATHER[1])
	C._layer_on(im, L)
	if kind == "bandit_boss":    # the fur mantle bunched up round his neck
		L = Px.img(CELL, CELL)
		Px.shaded_ellipse(L, 18.0, 36.0, 3.2, 5.8, P.WOOL, 0, 2, false, 0.4)
		C._layer_on(im, L)
	# head turned face-up (rotated the eyes-closed head)
	var hd := blink_head.duplicate() as Image
	hd.rotate_90(COUNTERCLOCKWISE)
	L = Px.img(CELL, CELL)
	_blit_at(L, hd, Vector2i(-4, 23))    # the 26x25 head canvas, face centre lands on (12.5, 36.5)
	C._layer_on(im, L)
	if kind == "swordsman":    # the shield fell flat on his chest
		L = Px.img(CELL, CELL)
		_shield(L, Vector2(23, 35))
		C._layer_on(im, L)
	elif kind == "guard":      # the tower shield too
		L = Px.img(CELL, CELL)
		_tower(L, Vector2(24, 35), 5.5, 5.0)
		C._layer_on(im, L)
	# near arm limp across the ground
	L = Px.img(CELL, CELL)
	C._arm(L, Vector2(21, 37), Vector2(17, 41), sleeve[1], P.SKIN[2], P.SKIN[3])
	C._layer_on(im, L)
	C._ink(im)
	im.fill_rect(Rect2i(0, FLOOR_Y, CELL, CELL - FLOOR_Y), CLEAR)
	return im
