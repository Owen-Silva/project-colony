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
		q["bh"] = (base["bh"] as Vector2) - Vector2(sw, 0)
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
					"smear": [-160.0, -35.0, 18.0, 5.0], "sc": "far", "mfront": true},
				{"bh": Vector2(8, -5), "fa": 8.0, "lean": 2, "by": 1, "hb": 1, "sq": 1, "fl": [1, 0], "bl": [-2, 0],
					"hit": true, "smear": [-80.0, 6.0, 16.0, 3.0], "sc": "far", "mfront": true},
			]
		"rifleman":  # shoulder + aim -> FIRE (recoil, muzzle flash) -> smoke
			return [
				{"fh": Vector2(5, -5), "ta": -4.0, "lean": -1},
				{"fh": Vector2(4, -5), "ta": -9.0, "lean": -2, "flash": true, "fl": [-1, 0]},
				{"fh": Vector2(5, -5), "ta": -4.0, "lean": -1, "smoke": true},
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
	var keg := Vector2(cx - 9.0, cy - 5.0)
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
		_:           # bandit rags: patched, rope belt, torn zig-zag hem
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

static func _belt(im: Image, ix: int, iy: int, hi: Color, lo: Color) -> void:
	for x in range(ix - 9, ix + 10):
		Px.tint(im, x, iy, hi)
		Px.tint(im, x, iy + 1, lo)
	Px.rect(im, ix + 1, iy, 2, 2, P.BRASS[2])
	Px.rect(im, ix + 1, iy, 1, 1, P.BRASS[3])

# --- Heads (20x20; centre lands on (cx + 0.5, 23.5 + head bob)) ----------------------------------------

static func _head(kind: String, blink: bool) -> Image:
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
		_:           # bandit: spiky wild hair, scowl, rag mask over the mouth with knot tails behind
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
			Px.rect(im, ix + 1, iy + 4, 10, 3, P.CLOTH_RED[1])    # rag mask
			Px.rect(im, ix + 1, iy + 4, 10, 1, P.CLOTH_RED[2])
			Px.rect(im, ix - 6, iy + 4, 3, 1, P.CLOTH_RED[1])     # knot tails
			Px.rect(im, ix - 8, iy + 5, 3, 1, P.CLOTH_RED[0])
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

## The bow string + (on release) the arrow streak: thin light lines on empty pixels, no ink around them.
static func _bow_string(im: Image, fh: Vector2, bh: Vector2, draw: int) -> void:
	var bend := 5.0 if draw == 2 else 3.0
	var half := 7.0 if draw == 2 else 8.0
	var top := fh + Vector2(-bend, -half)
	var bot := fh + Vector2(-bend, half)
	var s := P.CLOTH_CREAM[3]
	if draw == 2:
		C._fx_seg(im, top, bh, s)
		C._fx_seg(im, bh, bot, s)
	else:
		var off := 1.0 if draw == 3 else 0.0
		C._fx_seg(im, top + Vector2(off, 0), bot + Vector2(off, 0), s)
	if draw == 3:
		for k in 2:
			C._fx_seg(im, Vector2(fh.x + 5 + k * 3, fh.y - 1 + k * 2), Vector2(fh.x + 13 + k * 3, fh.y - 1 + k * 2), P.WHITE)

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
		_:
			Px.shaded_ellipse(L, 23.0, 36.0, 6.5, 4.6, P.DIRT, 1, 3, false, 0.6)
			C._rim(L, P.DIRT[0])
	for y in range(32, 41):
		Px.tint(L, 27, y, P.LEATHER[2])
		Px.tint(L, 28, y, P.LEATHER[1])
	C._layer_on(im, L)
	# head turned face-up (rotated the eyes-closed head)
	var hd := blink_head.duplicate() as Image
	hd.rotate_90(COUNTERCLOCKWISE)
	L = Px.img(CELL, CELL)
	L.blit_rect(hd, Rect2i(Vector2i.ZERO, hd.get_size()), Vector2i(1, 26))
	C._layer_on(im, L)
	if kind == "swordsman":    # the shield fell flat on his chest
		L = Px.img(CELL, CELL)
		_shield(L, Vector2(23, 35))
		C._layer_on(im, L)
	# near arm limp across the ground
	L = Px.img(CELL, CELL)
	C._arm(L, Vector2(21, 37), Vector2(17, 41), sleeve[1], P.SKIN[2], P.SKIN[3])
	C._layer_on(im, L)
	C._ink(im)
	return im
