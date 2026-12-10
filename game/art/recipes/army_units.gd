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
	"bandit_sapper", "bandit_boss",
	"axeman", "crossbowman", "rifler", "grenadier", "trooper", "machine_gunner", "sniper", "rocket_soldier",
	"engineer", "bandit_musket", "bandit_bomber", "bandit_gunner"]
## Two-handed weapons (musket, great axe): the far hand rides the weapon, GRIP px up from the near hand.
const TWO_HAND := {"rifleman": 7.0, "bandit_boss": 5.0, "crossbowman": 5.0, "rifler": 7.0, "trooper": 6.0,
	"machine_gunner": 6.0, "sniper": 7.0, "rocket_soldier": 6.0, "bandit_musket": 6.0, "bandit_gunner": 7.0}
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
	var wb: Dictionary = WALK_BASE.get(kind, base)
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
		var q := wb.duplicate()
		var sw: int = WALK_SW[i]
		q["fl"] = WALK_FL[i]; q["bl"] = WALK_BL[i]; q["by"] = WALK_BY[i]; q["hb"] = WALK_HB[i]
		q["fh"] = (wb["fh"] as Vector2) + Vector2(sw, 0)
		q["bh"] = (wb.get("bh", Vector2(-7, 2)) as Vector2) - Vector2(sw, 0)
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
	if kind in V021:
		return _v021_base(kind)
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
	if kind in V021:
		return _v021_attack(kind)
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
	if kind in V021_BACK:
		L = Px.img(CELL, CELL)
		_v021_back(L, kind, cx, cy)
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
	if q.get("kneel", false):
		_kneel_legs(im, kind, legs)
	else:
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
		_:
			if kind in V021:
				_v021_fx(im, kind, q, fh, fi)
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
	if kind in V021:
		return _v021_tip(kind, q, fh)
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
		_:
			if kind in V021:
				_v021_weapon(L, kind, q, fh)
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
		"grenadier", "bandit_bomber":
			for g: Vector3 in _thrown(kind, q, fh):
				_bomb(L, Vector2(g.x, g.y), g.z)
		"engineer":
			_armband(im, sf, fh)
	C._layer_on(im, L)

static func _sleeves(kind: String) -> Array:
	if kind in V021:
		return _v021_sleeves(kind)
	match kind:
		"swordsman", "guard": return [P.METAL[1], P.METAL[2]]
		"bandit_thug", "bandit_boss": return [P.SKIN[1], P.SKIN[2]]      # bare, brawny arms
		"rifleman": return [KEY[1], KEY[2]]                              # coat sleeves
		"bandit_archer": return [P.DIRT[1], P.DIRT[2]]
		"bandit_sapper": return [P.CANVAS[0], P.CANVAS[1]]
		_: return [P.CLOTH_CREAM[1], P.CLOTH_CREAM[2]]   # padded gambeson sleeves / the medic's tunic

static func _legs(kind: String) -> Array:
	if kind in V021:
		return _v021_legs(kind)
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
	if kind in ERA2:
		_boots(im, x, bottom, near)
	if kind == "rifleman" or kind == "grenadier":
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
	if kind in V021:
		_v021_torso(im, kind, cx, cy, rx, ry, ix, iy)
		return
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
	if kind in V021:
		_v021_head(big, kind, blink)
		return big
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
			if kind in V021:
				_v021_down_gear(L, kind)
			else:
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
		"axeman", "rifler", "grenadier", "trooper", "machine_gunner", "sniper", "rocket_soldier", "engineer":
			Px.shaded_ellipse(L, 23.0, 36.0, 6.5, 4.6, KEY, 1, 3, false, 0.6)
			C._rim(L, KEY[0])
			_v021_down_marks(L, kind)
		"crossbowman":
			Px.shaded_ellipse(L, 23.0, 36.0, 6.5, 4.6, P.CLOTH_CREAM, 1, 3, false, 0.6)
			C._rim(L, P.CLOTH_CREAM[0])
			for k in 8:
				Px.tint(L, 19 + k, 33 + k, KEY[2])
				Px.tint(L, 20 + k, 33 + k, KEY[1])
		"bandit_bomber":
			Px.shaded_ellipse(L, 23.0, 36.0, 6.5, 4.6, P.LEATHER, 1, 3, false, 0.6)
			C._rim(L, P.LEATHER[0])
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

# --- v0.2.1 (L13): nine more soldiers and three more bandits ----------------------------------------
# All drawn from the same body (characters.gd) and the same _frame as the first ten kinds; every hook into the
# shared functions is a `kind in V021` branch, so the first ten kinds stay pixel-identical.

const V021 := ["axeman", "crossbowman", "rifler", "grenadier", "trooper", "machine_gunner", "sniper",
	"rocket_soldier", "engineer", "bandit_musket", "bandit_bomber", "bandit_gunner"]
## Era-2 troops: drab helmets / webbing / trousers, black ankle boots; the jacket stays team colour.
const ERA2 := ["trooper", "machine_gunner", "sniper", "rocket_soldier", "engineer"]
## Kinds with something on the back (drawn behind the far arm).
const V021_BACK := ["crossbowman", "engineer", "bandit_bomber"]
## Kinds that kneel to shoot walk upright: their walk cycle starts from this pose instead of the base pose.
const WALK_BASE := {
	"machine_gunner": {"fh": Vector2(5, 2), "ta": -14.0},
	"sniper": {"fh": Vector2(4, 2), "ta": -72.0},
}
## Olive drab (helmets, webbing, trousers, the launcher tube): no palette ramp is olive, so it is mixed here.
const DRAB := [Color(0.18, 0.2, 0.14), Color(0.29, 0.33, 0.2), Color(0.42, 0.455, 0.27), Color(0.58, 0.6, 0.37)]

static func _v021_base(kind: String) -> Dictionary:
	match kind:
		"axeman":         # bearded axe held up in the near hand, blade forward by the face
			return {"fh": Vector2(6, 1), "bh": Vector2(-7, 2), "ta": -78.0}
		"crossbowman":    # crossbow levelled at the hip, cocked; the pavise on his back
			return {"fh": Vector2(7, 0), "bh": Vector2(2, 1), "ta": -12.0, "cocked": true}
		"rifler":         # long rifle sloped on the shoulder, muzzle straight up
			return {"fh": Vector2(4, 2), "ta": -80.0}
		"grenadier":      # a lit grenade in the low near hand
			return {"fh": Vector2(6, 3), "bh": Vector2(-7, 2)}
		"trooper":        # carbine at the low ready
			return {"fh": Vector2(5, 1), "ta": -28.0}
		"machine_gunner": # kneeling behind the gun, bipod down
			return {"fh": Vector2(6, 0), "ta": 0.0, "kneel": true, "tall": -1}
		"sniper":         # kneeling, scoped rifle at the shoulder
			return {"fh": Vector2(6, -4), "ta": -6.0, "kneel": true, "tall": -1}
		"rocket_soldier": # tube on the shoulder, the flared back end sticking out behind him
			return {"fh": Vector2(6, -4), "ta": -4.0}
		"engineer":       # big wrench up in the near hand
			return {"fh": Vector2(6, 2), "bh": Vector2(-7, 2), "ta": -62.0}
		"bandit_musket":  # brass blunderbuss low at the hip, hunched
			return {"fh": Vector2(6, 2), "ta": -20.0, "hunch": 1, "lean": 1}
		"bandit_bomber":  # a fat fizzing bomb in the low near hand, the sack of bombs on his back
			return {"fh": Vector2(6, 4), "bh": Vector2(-7, 2), "hunch": 1, "lean": 1}
		_:                # bandit_gunner: drum gun at the hip, hunched
			return {"fh": Vector2(6, 3), "ta": -10.0, "hunch": 1, "lean": 1}

static func _v021_attack(kind: String) -> Array:
	match kind:
		"axeman":         # wind up overhead -> chop (smear) -> blade bites low (burst)
			return [
				{"fh": Vector2(1, -9), "ta": -150.0, "back": true, "lean": -1, "by": -1, "hb": -1},
				{"fh": Vector2(7, -4), "ta": -30.0, "lean": 2, "smear": [-150.0, -25.0, 17.0, 5.0], "sc": "near",
					"fl": [1, 0], "bl": [-2, 0]},
				{"fh": Vector2(8, 2), "ta": 40.0, "lean": 2, "by": 1, "hb": 2, "sq": 1, "hit": true, "fl": [1, 0],
					"bl": [-2, 0]},
			]
		"crossbowman":    # shoulder + aim -> loose (bolt streak) -> crank it back, bow tipped down
			return [
				{"fh": Vector2(6, -5), "bh": Vector2(1, -4), "ta": -3.0, "lean": -1},
				{"fh": Vector2(5, -5), "bh": Vector2(0, -4), "ta": -6.0, "lean": -2, "bolt": true, "cocked": false},
				{"fh": Vector2(5, 1), "bh": Vector2(1, 4), "ta": 40.0, "cocked": false},
			]
		"rifler":         # shoulder + aim -> FIRE (recoil, flash) -> smoke
			return [
				{"fh": Vector2(5, -6), "ta": -3.0, "lean": -1},
				{"fh": Vector2(4, -6), "ta": -8.0, "lean": -2, "flash": true, "fl": [-1, 0]},
				{"fh": Vector2(5, -6), "ta": -3.0, "lean": -1, "smoke": true},
			]
		"grenadier":      # wind back behind the head -> throw (smear) -> the grenade arcs away
			return [
				{"fh": Vector2(-7, -7), "back": true, "lean": -1, "hb": -1},
				{"fh": Vector2(7, -8), "lean": 2, "smear": [-160.0, -40.0, 15.0, 4.0], "nade": false,
					"fly": Vector2(5, -5), "fl": [1, 0], "bl": [-2, 0]},
				{"fh": Vector2(8, -2), "lean": 1, "nade": false, "fly": Vector2(11, -11)},
			]
		"trooper":        # aim -> fire -> fire again (a spent case flies)
			return [
				{"fh": Vector2(5, -5), "ta": -3.0, "lean": -1},
				{"fh": Vector2(4, -5), "ta": -7.0, "lean": -2, "flash": true},
				{"fh": Vector2(5, -5), "ta": -4.0, "lean": -1, "flash": true, "casing": true},
			]
		"machine_gunner": # a burst: flash -> cases -> flash
			return [
				{"flash": true},
				{"ta": -2.0, "casing": true},
				{"flash": true, "casing": true},
			]
		"sniper":         # hold breath -> crack (flash) -> smoke
			return [
				{"ta": -5.0},
				{"ta": -10.0, "lean": -1, "flash": true},
				{"ta": -6.0, "smoke": true},
			]
		"rocket_soldier": # aim -> fire (flash out the front, backblast out the back) -> smoke, tube empty
			return [
				{"ta": -6.0, "lean": -1},
				{"ta": -8.0, "lean": -2, "fired": true, "flash": true, "fl": [-1, 0]},
				{"ta": -5.0, "lean": -1, "fired": true, "smoke": true},
			]
		"engineer":       # raise -> swing (smear) -> clang (burst)
			return [
				{"fh": Vector2(2, -8), "ta": -120.0, "back": true, "lean": -1, "by": -1, "hb": -1},
				{"fh": Vector2(8, -3), "ta": -20.0, "lean": 2, "smear": [-130.0, -15.0, 15.0, 4.0], "sc": "near"},
				{"fh": Vector2(8, 2), "ta": 30.0, "lean": 2, "by": 1, "hb": 2, "sq": 1, "hit": true},
			]
		"bandit_musket":  # bring it up -> BOOM (big flash, recoil) -> smoke
			return [
				{"fh": Vector2(6, -3), "ta": -4.0, "lean": 0},
				{"fh": Vector2(4, -3), "ta": -12.0, "lean": -1, "flash": true, "fl": [-1, 0]},
				{"fh": Vector2(6, -3), "ta": -4.0, "lean": 0, "smoke": true},
			]
		"bandit_bomber":  # swing back low -> underarm lob (speed lines) -> the bomb sails off
			return [
				{"fh": Vector2(-5, 5), "lean": 0},
				{"fh": Vector2(8, -1), "lean": 2, "nade": false, "fly": Vector2(4, -6), "lines": true},
				{"fh": Vector2(8, -3), "lean": 1, "nade": false, "fly": Vector2(10, -13)},
			]
		_:                # bandit_gunner: spray from the hip
			return [
				{"ta": -8.0, "flash": true},
				{"ta": -12.0, "lean": 0, "casing": true},
				{"ta": -8.0, "flash": true, "casing": true},
			]

static func _v021_sleeves(kind: String) -> Array:
	match kind:
		"axeman", "bandit_gunner": return [P.LEATHER[1], P.LEATHER[2]]
		"crossbowman": return [P.CLOTH_CREAM[1], P.CLOTH_CREAM[2]]
		"sniper": return [DRAB[1], DRAB[2]]
		"bandit_musket": return [P.DIRT[1], P.DIRT[2]]
		"bandit_bomber": return [P.SKIN[1], P.SKIN[2]]
		_: return [KEY[1], KEY[2]]

static func _v021_legs(kind: String) -> Array:
	match kind:
		"crossbowman": return [P.WOOL[0], P.WOOL[1], P.WOOL[2]]
		"rifler": return [P.STONE[0], P.STONE[1], P.STONE[2]]
		"grenadier": return [P.CLOTH_CREAM[1], P.CLOTH_CREAM[2], P.CLOTH_CREAM[3]]
		"bandit_musket", "bandit_bomber", "bandit_gunner": return [P.BARK[0], P.BARK[1], P.BARK[2]]
		"axeman": return [P.LEATHER[0], P.LEATHER[1], P.LEATHER[2]]
		_: return [DRAB[0], DRAB[1], DRAB[2]]

## Black ankle boots on an era-2 leg (the boot rows of C._leg).
static func _boots(im: Image, x: int, bottom: int, near: bool) -> void:
	for y in range(bottom - 2, bottom + 1):
		for xx in range(x, x + 4):
			if Px.get_a(im, xx, y) > 0.5:
				var top_left := xx == x and y == bottom - 2
				im.set_pixel(xx, y, P.STONE[2] if top_left else (P.STONE[1] if near else P.STONE[0]))

## Kneeling legs: far knee on the ground with the shin flat out behind, near thigh forward, near boot planted.
static func _kneel_legs(im: Image, kind: String, legs: Array) -> void:
	var boot: Color = P.STONE[0] if kind in ERA2 else P.LEATHER[0]
	var L := Px.img(CELL, CELL)
	Px.rect(L, 19, 37, 3, 4, legs[0])
	Px.rect(L, 12, 39, 9, 3, legs[0])
	Px.rect(L, 12, 39, 9, 1, legs[1])
	Px.rect(L, 9, 38, 3, 4, boot)
	C._layer_on(im, L)
	L = Px.img(CELL, CELL)
	Px.rect(L, 24, 35, 10, 3, legs[1])
	Px.rect(L, 24, 35, 10, 1, legs[2])
	Px.rect(L, 31, 37, 3, 3, legs[1])
	Px.rect(L, 31, 37, 1, 3, legs[2])
	Px.rect(L, 31, 40, 5, 2, boot)
	Px.rect(L, 31, 40, 2, 1, P.STONE[2] if kind in ERA2 else P.LEATHER[1])
	C._layer_on(im, L)

static func _v021_torso(im: Image, kind: String, cx: float, cy: float, rx: float, ry: float, ix: int, iy: int) -> void:
	var top := int(cy) - 5
	match kind:
		"axeman":   # team tunic over a mail shirt (the mail shows at the hem), fur collar, leather belt
			Px.shaded_ellipse(im, cx, cy, rx, ry, KEY, 1, 3, false, 0.6)
			C._rim(im, KEY[0])
			var hem := int(cy + ry)
			for x in range(ix - 7, ix + 8):
				Px.tint(im, x, hem - 1, P.METAL[2] if (x + hem) % 2 == 0 else P.METAL[1])
				Px.tint(im, x, hem, P.METAL[1] if (x + hem) % 2 == 0 else P.METAL[0])
			Px.rect(im, ix - 3, top - 1, 7, 2, P.HAIR[2])
			Px.rect(im, ix - 3, top - 1, 7, 1, P.HAIR[3])
			_belt(im, ix, iy, P.LEATHER[2], P.LEATHER[1])
		"crossbowman":    # quilted cream gambeson, a wide team sash across it
			Px.shaded_ellipse(im, cx, cy, rx, ry, P.CLOTH_CREAM, 1, 3, false, 0.6)
			C._rim(im, P.CLOTH_CREAM[0])
			for x in range(ix - 6, ix + 7, 3):
				for y in range(int(cy - ry) + 2, int(cy + ry)):
					Px.tint(im, x, y, P.CLOTH_CREAM[1])
			for k in 12:
				Px.tint(im, ix - 6 + k, top + k, KEY[2])
				Px.tint(im, ix - 5 + k, top + k, KEY[2])
				Px.tint(im, ix - 4 + k, top + k, KEY[1])
			_belt(im, ix, iy, P.LEATHER[2], P.LEATHER[1])
		"rifler":   # short team jacket, black crossbelt, brass buttons
			Px.shaded_ellipse(im, cx, cy, rx, ry, KEY, 1, 3, false, 0.6)
			C._rim(im, KEY[0])
			for k in 11:
				Px.tint(im, ix + 4 - k, top + k, P.STONE[0])
				Px.tint(im, ix + 5 - k, top + k, P.STONE[1])
			for y in range(top + 2, iy, 2):
				Px.tint(im, ix + 4, y, P.BRASS[3])
			_belt(im, ix, iy, P.STONE[1], P.STONE[0])
		"grenadier":     # team coat, crossed cream belts, the grenade pouch on the hip
			Px.shaded_ellipse(im, cx, cy, rx, ry, KEY, 1, 3, false, 0.6)
			C._rim(im, KEY[0])
			for k in 11:
				Px.tint(im, ix + 4 - k, top + k, P.CLOTH_CREAM[3])
				Px.tint(im, ix - 5 + k, top + k, P.CLOTH_CREAM[2])
			_belt(im, ix, iy, P.CLOTH_CREAM[3], P.CLOTH_CREAM[1])
			Px.rect(im, ix - 7, iy - 1, 4, 4, P.LEATHER[1])
			Px.rect(im, ix - 7, iy - 1, 4, 1, P.LEATHER[2])
			Px.put(im, ix - 6, iy + 1, P.BRASS[3])
		"trooper", "machine_gunner", "sniper", "rocket_soldier", "engineer":
			# team field jacket under drab webbing: one strap over the shoulder, belt, two pouches
			Px.shaded_ellipse(im, cx, cy, rx, ry, KEY, 1, 3, false, 0.6)
			C._rim(im, KEY[0])
			if kind == "sniper":    # drab camo patches; the team colour still shows between them
				for p: Vector2i in [Vector2i(-4, -2), Vector2i(2, 1), Vector2i(-1, -4), Vector2i(4, -3), Vector2i(-5, 2)]:
					Px.tint(im, ix + p.x, int(cy) + p.y, DRAB[1])
					Px.tint(im, ix + p.x + 1, int(cy) + p.y, DRAB[2])
			if kind == "machine_gunner":    # brass ammo belt over the shoulder
				for k in 11:
					Px.tint(im, ix + 4 - k, top + k, P.BRASS[3] if k % 2 == 0 else P.BRASS[1])
					Px.tint(im, ix + 5 - k, top + k, P.BRASS[2])
			else:
				for y in range(top, iy):
					Px.tint(im, ix + 1, y, DRAB[2])
					Px.tint(im, ix + 2, y, DRAB[1])
			_belt(im, ix, iy, DRAB[2], DRAB[0])
			for px: int in [ix + 4, ix - 6]:
				Px.rect(im, px, iy - 2, 3, 2, DRAB[1])
				Px.rect(im, px, iy - 2, 3, 1, DRAB[2])
			if kind == "engineer":    # tool pouch with a hammer handle sticking out
				Px.rect(im, ix - 2, iy + 2, 3, 2, P.LEATHER[1])
				Px.put(im, ix - 1, iy + 1, P.WOOD[3])
		"bandit_musket":   # rags like the other bandits, a powder horn on a strap
			_rags(im, cx, cy, rx, ry, ix, iy, P.DIRT)
			for k in 9:
				Px.tint(im, ix - 4 + k, top + k, P.LEATHER[1])
			Px.poly(im, PackedVector2Array([Vector2(ix + 1, iy - 1), Vector2(ix + 6, iy - 3), Vector2(ix + 6, iy),
				Vector2(ix + 2, iy + 1)]), P.CLOTH_CREAM[3])
			Px.rect(im, ix + 1, iy, 4, 1, P.CLOTH_CREAM[1])
			Px.put(im, ix + 6, iy - 3, P.BRASS[2])
		"bandit_bomber":   # open leather vest over a bare chest, soot, rope belt
			Px.shaded_ellipse(im, cx, cy, rx, ry, P.LEATHER, 1, 3, false, 0.6)
			C._rim(im, P.LEATHER[0])
			for y in range(int(cy - ry) + 1, iy):
				Px.tint(im, ix + 3, y, P.SKIN[2])
				Px.tint(im, ix + 4, y, P.SKIN[3])
				Px.tint(im, ix + 5, y, P.SKIN[2])
			for p: Vector2i in [Vector2i(-3, -1), Vector2i(-2, 1), Vector2i(1, -3)]:
				Px.tint(im, ix + p.x, int(cy) + p.y, P.STONE[1])
			_belt(im, ix, iy, P.ROPE[1], P.ROPE[0])
		_:    # bandit_gunner: rags under two crossed brass bandoliers
			_rags(im, cx, cy, rx, ry, ix, iy, P.DIRT)
			for k in 11:
				Px.tint(im, ix + 4 - k, top + k, P.BRASS[3] if k % 2 == 0 else P.BRASS[1])
				Px.tint(im, ix - 5 + k, top + k, P.BRASS[2] if k % 2 == 0 else P.BRASS[1])

## The bandits' torn tunic (same recipe as the thug's) in ramp `r`, with the rope belt.
static func _rags(im: Image, cx: float, cy: float, rx: float, ry: float, ix: int, iy: int, r: Array) -> void:
	Px.shaded_ellipse(im, cx, cy, rx, ry, r, 1, 3, false, 0.6)
	var hem := int(cy + ry)
	for k in range(-6, 7, 3):
		Px.poly(im, PackedVector2Array([Vector2(ix + k - 1, hem - 1), Vector2(ix + k + 2, hem - 1),
			Vector2(ix + k + 0.5, hem + 2)]), r[1])
	C._rim(im, r[0])
	Px.rect(im, ix - 5, int(cy) - 3, 3, 3, P.CLOTH_CREAM[1])
	Px.put(im, ix - 5, int(cy) - 3, P.INK_SOFT)
	Px.put(im, ix - 3, int(cy) - 1, P.INK_SOFT)
	_belt(im, ix, iy, P.ROPE[1], P.ROPE[0])

# --- v0.2.1 heads ------------------------------------------------------------------------------------

static func _v021_head(big: Image, kind: String, blink: bool) -> void:
	match kind:
		"axeman":
			_spike_helm(big, blink)
		"crossbowman":
			_sallet(big, blink)
		"rifler":
			_shako(big, blink)
		"grenadier":
			_mitre(big, blink)
		"trooper", "machine_gunner", "rocket_soldier", "engineer":
			_helmet(big, kind, blink)
		"sniper":
			_boonie(big, blink)
		"bandit_musket":    # the rag hood, plus an eye patch
			_rag_hood(big, blink)
			Px.rect(big, 17, 16, 3, 2, P.INK)
			C._seg(big, Vector2(17, 16), Vector2(12, 14), P.INK_SOFT, 1)
		"bandit_bomber":    # the bandana, plus a scruffy singed beard
			_bandana(big, blink)
			Px.poly(big, PackedVector2Array([Vector2(12, 21), Vector2(20.5, 20.5), Vector2(18.5, 24.5),
				Vector2(13, 24.5)]), P.HAIR[1])
			Px.rect(big, 17, 20, 3, 1, P.HAIR[0])
		_:
			_beanie_mask(big, blink)

static func _face_bits(big: Image, blink: bool) -> void:
	_brow_shadow(big, 12, 15)
	C._eyes(big, 15, 17, blink)
	Px.rect(big, 18, 19, 2, 1, P.SKIN[3].lerp(P.BERRY[3], 0.55))

## Axeman: a conical steel helm with a spike and a nose guard over a big bushy beard.
static func _spike_helm(big: Image, blink: bool) -> void:
	Px.rect(big, 4, 14, 4, 5, P.HAIR[2])
	Px.rect(big, 4, 14, 2, 3, P.HAIR[1])
	_face_bits(big, blink)
	Px.poly(big, PackedVector2Array([Vector2(10, 19), Vector2(21, 19.5), Vector2(21, 22), Vector2(17.5, 26),
		Vector2(12, 25), Vector2(9.5, 21.5)]), P.HAIR[2])
	Px.rect(big, 11, 23, 6, 2, P.HAIR[1])
	Px.rect(big, 17, 20, 3, 1, P.HAIR[0])
	Px.put(big, 19, 21, P.HAIR[3])
	var h := Px.img(HEAD_W, HEAD_H)
	Px.ellipse(h, 12.0, 14.5, 8.4, 6.8, P.METAL[2])
	Px.poly(h, PackedVector2Array([Vector2(7.5, 10), Vector2(11.5, 0.5), Vector2(16.5, 10)]), P.METAL[2])
	C._shade_blob(h, 9.5, 8.0, 9.5, 9.5, P.METAL, 1, 3, 0.35)
	h.fill_rect(Rect2i(0, 15, HEAD_W, HEAD_H - 15), CLEAR)
	Px.rect(h, 3, 14, 18, 1, P.METAL[1])
	Px.rect(h, 16, 15, 2, 3, P.METAL[2])
	Px.put(h, 16, 15, P.METAL[3])
	Px.put(h, 9, 6, P.METAL[4])
	C._rim(h, P.METAL[0])
	C._layer_on(big, h)

## Crossbowman: a sallet, the steel tail swept down over the nape, a team tuft on top.
static func _sallet(big: Image, blink: bool) -> void:
	Px.rect(big, 4, 15, 4, 3, P.HAIR[1])
	_face_bits(big, blink)
	var h := Px.img(HEAD_W, HEAD_H)
	Px.ellipse(h, 12.0, 14.0, 8.5, 6.8, P.METAL[2])
	h.fill_rect(Rect2i(0, 14, HEAD_W, HEAD_H - 14), CLEAR)
	Px.poly(h, PackedVector2Array([Vector2(7, 11), Vector2(1, 15.5), Vector2(0.5, 18), Vector2(3.5, 17.5),
		Vector2(8, 14)]), P.METAL[2])
	C._shade_blob(h, 9.0, 9.0, 9.5, 9.0, P.METAL, 1, 3, 0.35)
	Px.rect(h, 6, 13, 15, 1, P.METAL[3])
	Px.put(h, 9, 8, P.METAL[4])
	C._rim(h, P.METAL[0])
	Px.rect(h, 9, 5, 4, 2, KEY[2])
	Px.rect(h, 8, 6, 2, 2, KEY[1])
	C._layer_on(big, h)

## Rifler: a tall black shako with a peak, a brass plate, a team cord and a team pompom.
static func _shako(big: Image, blink: bool) -> void:
	Px.rect(big, 4, 15, 4, 3, P.HAIR[1])
	_face_bits(big, blink)
	var h := Px.img(HEAD_W, HEAD_H)
	Px.rect(h, 7, 4, 11, 10, P.STONE[1])
	Px.rect(h, 7, 4, 3, 10, P.STONE[2])
	Px.rect(h, 16, 4, 2, 10, P.STONE[0])
	Px.rect(h, 6, 4, 13, 1, P.STONE[2])
	Px.rect(h, 7, 11, 11, 1, KEY[1])
	Px.rect(h, 7, 12, 11, 1, KEY[2])
	Px.rect(h, 13, 6, 3, 3, P.BRASS[2])
	Px.put(h, 13, 6, P.BRASS[3])
	C._rim(h, P.STONE[0])
	Px.poly(h, PackedVector2Array([Vector2(12, 13), Vector2(21, 13), Vector2(20, 15), Vector2(13, 14.5)]), P.INK_SOFT)
	Px.ellipse(h, 11.5, 2.2, 2.0, 2.2, KEY[2])
	Px.put(h, 11, 1, KEY[3])
	C._layer_on(big, h)

## Grenadier: a tall pointed team mitre cap with a brass front plate and band, and a moustache.
static func _mitre(big: Image, blink: bool) -> void:
	Px.rect(big, 4, 15, 4, 3, P.HAIR[1])
	_face_bits(big, blink)
	Px.rect(big, 16, 20, 5, 1, P.HAIR[1])
	var h := Px.img(HEAD_W, HEAD_H)
	Px.poly(h, PackedVector2Array([Vector2(5.5, 14), Vector2(7, 6), Vector2(11, 1), Vector2(14.5, 0.5),
		Vector2(17.5, 3.5), Vector2(19.5, 14)]), KEY[2])
	C._shade_blob(h, 9.0, 5.0, 10.0, 11.0, KEY, 1, 3, 0.35)
	Px.poly(h, PackedVector2Array([Vector2(12.5, 13), Vector2(13, 5.5), Vector2(15.5, 3.5), Vector2(18, 13)]),
		P.BRASS[2])
	C._seg(h, Vector2(13, 12), Vector2(13.5, 6), P.BRASS[3], 1)
	C._rim(h, KEY[0])
	Px.rect(h, 5, 12, 15, 2, P.BRASS[1])
	Px.rect(h, 5, 12, 15, 1, P.BRASS[3])
	Px.put(h, 14, 0, P.CLOTH_CREAM[3])
	Px.put(h, 15, 0, P.CLOTH_CREAM[2])
	C._layer_on(big, h)

## Era-2: a drab steel helmet with a lip all round (plus per-kind extras: scrim, moustache, ear muffs, goggles).
static func _helmet(big: Image, kind: String, blink: bool) -> void:
	Px.rect(big, 4, 15, 4, 3, P.HAIR[1])
	_face_bits(big, blink)
	if kind == "machine_gunner":
		Px.rect(big, 16, 20, 5, 1, P.HAIR[1])
	if kind == "trooper":    # stubble
		for p: Vector2i in [Vector2i(14, 21), Vector2i(16, 21), Vector2i(18, 21), Vector2i(15, 22), Vector2i(17, 22)]:
			Px.tint(big, p.x, p.y, P.SKIN[1])
	var h := Px.img(HEAD_W, HEAD_H)
	Px.shaded_ellipse(h, 12.0, 14.0, 8.5, 7.2, DRAB, 1, 3, false, 0.35)
	h.fill_rect(Rect2i(0, 14, HEAD_W, HEAD_H - 14), CLEAR)
	Px.rect(h, 2, 13, 21, 2, DRAB[1])
	Px.rect(h, 3, 13, 19, 1, DRAB[2])
	Px.put(h, 9, 8, DRAB[3])
	if kind == "trooper":    # a net / scrim on the dome
		for p: Vector2i in [Vector2i(8, 10), Vector2i(12, 8), Vector2i(16, 10), Vector2i(10, 11), Vector2i(14, 11),
				Vector2i(18, 12), Vector2i(6, 12)]:
			Px.tint(h, p.x, p.y, DRAB[0])
	C._rim(h, DRAB[0])
	if kind == "engineer":   # goggles pushed up on the helmet
		Px.rect(h, 11, 10, 9, 2, P.LEATHER[0])
		Px.rect(h, 13, 9, 3, 3, P.BRASS[2])
		Px.rect(h, 17, 9, 3, 3, P.BRASS[2])
		Px.put(h, 14, 10, P.METAL[4])
		Px.put(h, 18, 10, P.METAL[4])
	C._layer_on(big, h)
	if kind == "rocket_soldier":    # ear defenders
		var e := Px.img(HEAD_W, HEAD_H)
		Px.rect(e, 8, 15, 4, 4, P.STONE[1])
		Px.rect(e, 8, 15, 4, 1, P.STONE[2])
		C._layer_on(big, e)

## Sniper: a floppy drab boonie hat pulled low and drab face paint.
static func _boonie(big: Image, blink: bool) -> void:
	Px.rect(big, 4, 15, 4, 3, P.HAIR[1])
	_brow_shadow(big, 12, 15)
	_brow_shadow(big, 12, 16)
	C._eyes(big, 15, 17, blink)
	for p: Vector2i in [Vector2i(12, 19), Vector2i(13, 20), Vector2i(17, 20), Vector2i(18, 20), Vector2i(20, 19)]:
		Px.tint(big, p.x, p.y, DRAB[2])
	var h := Px.img(HEAD_W, HEAD_H)
	Px.ellipse(h, 12.5, 12.0, 7.0, 5.0, DRAB[2])
	h.fill_rect(Rect2i(0, 14, HEAD_W, HEAD_H - 14), CLEAR)
	Px.poly(h, PackedVector2Array([Vector2(0.5, 16.5), Vector2(4, 13), Vector2(21, 13), Vector2(24.5, 16),
		Vector2(22, 16.5), Vector2(19, 15), Vector2(5, 15), Vector2(2.5, 17)]), DRAB[1])
	C._shade_blob(h, 10.0, 8.0, 9.0, 7.0, DRAB, 1, 3, 0.35)
	Px.rect(h, 5, 12, 15, 1, DRAB[0])
	C._rim(h, DRAB[0])
	C._layer_on(big, h)

## Bandit gunner: a dark knit beanie and a team rag mask with knot tails.
static func _beanie_mask(big: Image, blink: bool) -> void:
	Px.rect(big, 4, 15, 4, 3, P.HAIR[0])
	_brow_shadow(big, 12, 15)
	C._eyes(big, 15, 17, blink)
	Px.rect(big, 14, 15, 3, 1, P.INK)
	for y in range(19, 23):
		for x in range(10, 23):
			if _is_skin(big.get_pixel(x, y)):
				big.set_pixel(x, y, KEY[2] if y == 19 else KEY[1])
	Px.rect(big, 4, 19, 4, 1, KEY[1])
	Px.rect(big, 2, 20, 3, 1, KEY[0])
	var b := Px.img(HEAD_W, HEAD_H)
	Px.shaded_ellipse(b, 12.0, 13.5, 8.6, 6.8, P.STONE, 0, 2, false, 0.4)
	b.fill_rect(Rect2i(0, 14, HEAD_W, HEAD_H - 14), CLEAR)
	for x in range(5, 20, 3):
		for y in range(8, 13):
			Px.tint(b, x, y, P.STONE[0])
	Px.rect(b, 3, 13, 19, 2, P.STONE[1])
	Px.rect(b, 3, 13, 19, 1, P.STONE[2])
	C._rim(b, P.INK_SOFT)
	C._layer_on(big, b)

# --- v0.2.1 gear ---------------------------------------------------------------------------------------

static func _pt(im: Image, p: Vector2, c: Color) -> void:
	Px.put(im, roundi(p.x), roundi(p.y), c)

static func _v021_weapon(im: Image, kind: String, q: Dictionary, fh: Vector2) -> void:
	var ta: float = q.get("ta", 0.0)
	match kind:
		"axeman":
			_axe(im, fh, ta)
		"crossbowman":
			_crossbow(im, fh, ta, q.get("cocked", false))
		"rifler":
			_long_rifle(im, fh, ta)
		"trooper":
			_carbine(im, fh, ta)
		"machine_gunner":
			_mg(im, fh, ta, q.get("kneel", false))
		"sniper":
			_scoped_rifle(im, fh, ta)
		"rocket_soldier":
			_launcher(im, fh, ta, q.get("fired", false))
		"engineer":
			_wrench(im, fh, ta)
		"bandit_musket":
			_blunderbuss(im, fh, ta)
		"bandit_gunner":
			_drum_gun(im, fh, ta)

## Bearded axe: haft with the hand low on it, a wide blade on the -v side near the top, a small back spike.
static func _axe(im: Image, h: Vector2, deg: float) -> void:
	var u := Vector2.from_angle(deg_to_rad(deg))
	var v := u.orthogonal()
	C._seg(im, h - u * 3.0, h + u * 15.0, P.WOOD[1], 2)
	C._seg(im, h - u * 3.0, h + u * 15.0, P.WOOD[2], 1)
	var B := Px.img(CELL, CELL)
	var bl := PackedVector2Array()
	for o: Vector2 in [u * 10.0 - v * 0.5, u * 9.0 - v * 4.0, u * 10.0 - v * 6.5, u * 14.0 - v * 7.0,
			u * 16.5 - v * 5.5, u * 15.5 - v * 0.5]:
		bl.append(h + o)
	Px.poly(B, bl, P.METAL[2])
	Px.poly(B, PackedVector2Array([h + u * 12.0 + v * 0.5, h + u * 13.0 + v * 3.0, h + u * 14.0 + v * 0.5]),
		P.METAL[2])
	var bc := h + u * 13.0 - v * 4.0
	C._shade_blob(B, bc.x - 2.0, bc.y - 2.0, 6.0, 6.0, P.METAL, 1, 3, 0.45)
	C._seg(B, h + u * 10.0 - v * 6.5, h + u * 14.0 - v * 7.0, P.METAL[4], 1)
	C._seg(B, h + u * 14.0 - v * 7.0, h + u * 16.5 - v * 5.5, P.METAL[4], 1)
	Px.paste(im, B, 0, 0)

## Crossbow: stock along u, a steel prod across it bent forward; the string drawn back to the nut when cocked.
static func _crossbow(im: Image, h: Vector2, deg: float, cocked: bool) -> void:
	var u := Vector2.from_angle(deg_to_rad(deg))
	var v := u.orthogonal()
	Px.poly(im, PackedVector2Array([h - u * 6.0 + v * 1.0, h - u * 6.0 - v * 2.5, h - u * 2.0 - v * 1.0,
		h - u * 2.0 + v * 1.0]), P.WOOD[2])
	C._seg(im, h - u * 3.0, h + u * 9.0, P.WOOD[1], 2)
	C._seg(im, h - u * 3.0 + v * 0.5, h + u * 8.0 + v * 0.5, P.WOOD[3], 1)
	var t0 := h + u * 6.0 + v * 5.0
	var t1 := h + u * 6.0 - v * 5.0
	var mid := h + u * 9.0
	var nut := h + u * 1.0 if cocked else h + u * 6.0
	C._seg(im, t0, nut, P.WOOL[2], 1)
	C._seg(im, t1, nut, P.WOOL[2], 1)
	C._seg(im, t0, mid, P.METAL[2], 1)
	C._seg(im, mid, t1, P.METAL[1], 1)
	_pt(im, t0, P.METAL[3])
	if cocked:    # a bolt on the groove
		C._seg(im, h + u * 1.0 + v * 1.0, h + u * 10.0 + v * 1.0, P.WOOD[3], 1)
		_pt(im, h + u * 10.5 + v * 1.0, P.METAL[3])

## Rifler's long rifle: musket stock, a long browned barrel with brass bands, no bayonet.
static func _long_rifle(im: Image, h: Vector2, deg: float) -> void:
	var u := Vector2.from_angle(deg_to_rad(deg))
	var v := u.orthogonal()
	Px.poly(im, PackedVector2Array([h - u * 6.5 + v * 1.0, h - u * 6.5 - v * 2.5, h - u * 1.0 - v * 1.0,
		h + u * 0.5 - v * 0.5, h + u * 0.5 + v * 1.0]), P.WOOD[1])
	C._seg(im, h - u * 5.5 - v * 1.5, h - u * 1.5 - v * 0.5, P.WOOD[0], 1)
	C._seg(im, h, h + u * 12.0, P.WOOD[1], 2)
	C._seg(im, h + u * 1.0 + v * 1.0, h + u * 17.0 + v * 1.0, P.METAL[1], 1)
	C._seg(im, h + u * 4.0 + v * 1.0, h + u * 15.0 + v * 1.0, P.METAL[2], 1)
	_pt(im, h + u * 6.0 + v * 0.5, P.BRASS[3])
	_pt(im, h + u * 11.0 + v * 0.5, P.BRASS[3])
	_pt(im, h + u * 1.5 + v * 1.5, P.METAL[3])

## Trooper's carbine: wooden stock, short steel body, a magazine hanging below.
static func _carbine(im: Image, h: Vector2, deg: float) -> void:
	var u := Vector2.from_angle(deg_to_rad(deg))
	var v := u.orthogonal()
	Px.poly(im, PackedVector2Array([h - u * 6.0 + v * 0.5, h - u * 6.0 - v * 2.5, h - u * 1.0 - v * 1.0,
		h - u * 1.0 + v * 1.0]), P.WOOD[2])
	C._seg(im, h - u * 1.0, h + u * 9.0, P.METAL[1], 2)
	C._seg(im, h + u * 0.0 + v * 0.5, h + u * 8.0 + v * 0.5, P.METAL[2], 1)
	C._seg(im, h + u * 9.0, h + u * 14.0, P.METAL[1], 1)
	C._seg(im, h + u * 4.0 - v * 1.0, h + u * 5.0 - v * 4.0, P.METAL[0], 2)
	C._seg(im, h + u * 6.0, h + u * 10.0, P.WOOD[2], 1)
	_pt(im, h + u * 12.5 + v * 1.0, P.METAL[2])

## Machine gun: heavy receiver, a perforated barrel jacket, a brass belt hanging off the side, bipod.
static func _mg(im: Image, h: Vector2, deg: float, bipod_down: bool) -> void:
	var u := Vector2.from_angle(deg_to_rad(deg))
	var v := u.orthogonal()
	Px.poly(im, PackedVector2Array([h - u * 6.0 + v * 1.0, h - u * 6.0 - v * 2.5, h - u * 1.0 - v * 1.5,
		h - u * 1.0 + v * 1.5]), P.WOOD[1])
	C._seg(im, h - u * 1.0, h + u * 6.0, P.METAL[1], 3)
	C._seg(im, h - u * 1.0 + v * 1.0, h + u * 6.0 + v * 1.0, P.METAL[2], 1)
	C._seg(im, h + u * 6.0, h + u * 13.0, P.METAL[2], 2)
	for k in 3:
		_pt(im, h + u * (7.5 + k * 2.0), P.METAL[0])
	C._seg(im, h + u * 13.0, h + u * 16.0, P.METAL[1], 1)
	_pt(im, h + u * 15.5 + v * 1.0, P.METAL[2])
	for k in 4:    # the belt of brass rounds dangling from the feed
		var p := h + u * (2.0 - k * 0.6) - v * (2.0 + k)
		_pt(im, p, P.BRASS[3] if k % 2 == 0 else P.BRASS[2])
		_pt(im, p + u, P.BRASS[1])
	var bp := h + u * 12.0
	if bipod_down:
		C._seg(im, bp, Vector2(bp.x + 2.0, 41.0), P.METAL[0], 1)
		C._seg(im, bp, Vector2(bp.x - 1.0, 41.0), P.METAL[1], 1)
	else:
		C._seg(im, bp - v * 1.5, bp - u * 5.0 - v * 1.5, P.METAL[0], 1)

## Sniper's rifle: drab stock, long thin barrel, a scope on top with a glint.
static func _scoped_rifle(im: Image, h: Vector2, deg: float) -> void:
	var u := Vector2.from_angle(deg_to_rad(deg))
	var v := u.orthogonal()
	Px.poly(im, PackedVector2Array([h - u * 6.5 + v * 1.0, h - u * 6.5 - v * 2.5, h - u * 1.0 - v * 1.0,
		h + u * 0.5 + v * 1.0]), DRAB[2])
	C._seg(im, h, h + u * 9.0, DRAB[1], 2)
	C._seg(im, h + u * 9.0 + v * 0.5, h + u * 16.0 + v * 0.5, P.METAL[1], 1)
	C._seg(im, h + u * 1.0 + v * 2.5, h + u * 7.0 + v * 2.5, P.METAL[0], 2)
	_pt(im, h + u * 7.5 + v * 3.0, P.METAL[4])
	_pt(im, h + u * 2.0 + v * 1.5, P.METAL[1])
	_pt(im, h + u * 6.0 + v * 1.5, P.METAL[1])

## Rocket launcher: a drab tube over the shoulder, flared at the back, the warhead poking out the front.
static func _launcher(im: Image, h: Vector2, deg: float, fired: bool) -> void:
	var u := Vector2.from_angle(deg_to_rad(deg))
	var v := u.orthogonal()
	Px.poly(im, PackedVector2Array([h - u * 16.0 + v * 2.0, h - u * 18.5 + v * 3.5, h - u * 18.5 - v * 3.5,
		h - u * 16.0 - v * 2.0]), DRAB[0])
	C._seg(im, h - u * 16.0, h + u * 9.0, DRAB[1], 3)
	C._seg(im, h - u * 16.0 + v * 1.0, h + u * 9.0 + v * 1.0, DRAB[2], 1)
	C._seg(im, h - u * 12.0 + v * 1.5, h - u * 12.0 - v * 1.5, KEY[2], 1)
	C._seg(im, h - u * 1.0, h - u * 1.0 - v * 3.5, DRAB[0], 1)
	C._seg(im, h + u * 4.0, h + u * 4.0 - v * 2.5, DRAB[0], 1)
	_pt(im, h + u * 2.0 + v * 2.5, P.METAL[3])
	C._seg(im, h + u * 8.5 + v * 1.5, h + u * 8.5 - v * 1.5, KEY[2], 1)
	if not fired:
		Px.poly(im, PackedVector2Array([h + u * 9.0 + v * 2.0, h + u * 13.0, h + u * 9.0 - v * 2.0]), P.METAL[2])
		_pt(im, h + u * 10.0 + v * 1.0, P.METAL[3])

## Engineer's big open-ended wrench.
static func _wrench(im: Image, h: Vector2, deg: float) -> void:
	var u := Vector2.from_angle(deg_to_rad(deg))
	var v := u.orthogonal()
	C._seg(im, h - u * 2.0, h + u * 9.0, P.METAL[1], 2)
	C._seg(im, h - u * 2.0 + v * 0.5, h + u * 8.0 + v * 0.5, P.METAL[3], 1)
	Px.poly(im, PackedVector2Array([h + u * 8.0 + v * 3.0, h + u * 12.5 + v * 3.0, h + u * 12.5 + v * 0.8,
		h + u * 10.5 + v * 0.8, h + u * 10.5 - v * 0.8, h + u * 12.5 - v * 0.8, h + u * 12.5 - v * 3.0,
		h + u * 8.0 - v * 3.0]), P.METAL[2])
	C._seg(im, h + u * 8.5 + v * 2.5, h + u * 12.0 + v * 2.5, P.METAL[3], 1)

## Bandit blunderbuss: a crude stock and a short brass barrel with a flared bell mouth.
static func _blunderbuss(im: Image, h: Vector2, deg: float) -> void:
	var u := Vector2.from_angle(deg_to_rad(deg))
	var v := u.orthogonal()
	Px.poly(im, PackedVector2Array([h - u * 6.0 + v * 1.0, h - u * 6.0 - v * 3.0, h - u * 1.0 - v * 1.0,
		h + u * 0.5 - v * 0.5, h + u * 0.5 + v * 1.0]), P.WOOD[1])
	C._seg(im, h - u * 5.0 - v * 1.5, h - u * 1.5 - v * 0.5, P.WOOD[0], 1)
	C._seg(im, h + v * 0.5, h + u * 10.5 + v * 0.5, P.BRASS[2], 2)
	C._seg(im, h + u * 1.0 + v * 1.5, h + u * 10.0 + v * 1.5, P.BRASS[3], 1)
	Px.poly(im, PackedVector2Array([h + u * 10.0 + v * 2.0, h + u * 13.5 + v * 3.8, h + u * 13.5 - v * 2.3,
		h + u * 10.0 - v * 0.5]), P.BRASS[2])
	C._seg(im, h + u * 13.5 + v * 3.5, h + u * 13.5 - v * 2.0, P.BRASS[4], 1)
	C._seg(im, h + u * 3.0 - v * 0.5, h + u * 6.0 - v * 0.5, P.ROPE[1], 1)

## Bandit drum gun: wooden stock, a short barrel, a big round drum magazine under it, a front grip.
static func _drum_gun(im: Image, h: Vector2, deg: float) -> void:
	var u := Vector2.from_angle(deg_to_rad(deg))
	var v := u.orthogonal()
	Px.poly(im, PackedVector2Array([h - u * 6.0 + v * 1.0, h - u * 6.0 - v * 2.5, h - u * 1.0 - v * 1.0,
		h - u * 1.0 + v * 1.0]), P.WOOD[2])
	C._seg(im, h - u * 1.0, h + u * 8.0, P.METAL[1], 2)
	C._seg(im, h + u * 8.0, h + u * 13.0, P.METAL[2], 1)
	for k in 3:
		_pt(im, h + u * (9.0 + k * 1.5) - v * 0.5, P.METAL[0])
	var dc := h + u * 3.5 - v * 3.0
	Px.shaded_ellipse(im, dc.x, dc.y, 3.0, 3.0, P.METAL, 0, 2, false, 0.4)
	_pt(im, dc, P.BRASS[2])
	C._seg(im, h + u * 8.0, h + u * 8.0 - v * 3.0, P.WOOD[1], 1)

## Grenadier's grenade / bomber's bomb: a round black shell with a short fuse.
static func _bomb(im: Image, p: Vector2, r: float) -> void:
	Px.shaded_ellipse(im, p.x, p.y, r, r, P.STONE, 0, 2, false, 0.4)
	_pt(im, p + Vector2(-r * 0.4, -r * 0.4), P.STONE[3])
	C._seg(im, p + Vector2(0, -r), p + Vector2(1.5, -r - 2.0), P.ROPE[0], 1)

## The grenades / bombs to draw: (x, y, radius). One in the hand unless "nade" is false; one in flight at "fly".
static func _thrown(kind: String, q: Dictionary, fh: Vector2) -> Array:
	var r := 2.5 if kind == "grenadier" else 3.5
	var out := []
	if q.get("nade", true):
		out.append(Vector3(fh.x + 1.0, fh.y - r + 0.5, r))
	if q.has("fly"):
		var f: Vector2 = fh + (q["fly"] as Vector2)
		out.append(Vector3(f.x, f.y, r))
	return out

## Engineer's yellow armband on the near sleeve.
static func _armband(im: Image, sf: Vector2, fh: Vector2) -> void:
	var p := sf.lerp(fh, 0.3)
	for dy in range(-1, 2):
		for dx in range(-1, 2):
			Px.tint(im, roundi(p.x) + dx, roundi(p.y) + dy, P.FLOWER[0])

## Back gear: the crossbowman's pavise, the engineer's pack + shovel, the bomber's sack of bombs.
static func _v021_back(im: Image, kind: String, cx: float, cy: float) -> void:
	match kind:
		"crossbowman":    # tall team pavise slung on the back
			var x0 := int(cx) - 14
			var y0 := int(cy) - 12
			Px.poly(im, PackedVector2Array([Vector2(x0, y0 + 2), Vector2(x0 + 4, y0), Vector2(x0 + 8, y0 + 2),
				Vector2(x0 + 8, y0 + 17), Vector2(x0, y0 + 17)]), KEY[2])
			C._shade_blob(im, x0 + 2.0, y0 + 3.0, 9.0, 14.0, KEY, 1, 3, 0.4)
			Px.rect(im, x0 + 3, y0 + 2, 2, 14, P.CLOTH_CREAM[2])
			Px.rect(im, x0 + 3, y0 + 2, 1, 14, P.CLOTH_CREAM[3])
			C._rim(im, P.WOOD[1])
		"engineer":       # drab pack, a shovel strapped to it blade-up behind the head
			C._seg(im, Vector2(cx - 9.0, cy + 2.0), Vector2(cx - 11.0, cy - 15.0), P.WOOD[2], 1)
			Px.poly(im, PackedVector2Array([Vector2(cx - 13.5, cy - 15.0), Vector2(cx - 8.5, cy - 15.0),
				Vector2(cx - 9.0, cy - 19.0), Vector2(cx - 11.0, cy - 20.5), Vector2(cx - 13.0, cy - 19.0)]), P.METAL[2])
			C._seg(im, Vector2(cx - 12.5, cy - 18.5), Vector2(cx - 12.5, cy - 15.5), P.METAL[3], 1)
			var p := Px.img(CELL, CELL)
			Px.rect(p, int(cx) - 13, int(cy) - 6, 6, 9, DRAB[1])
			Px.rect(p, int(cx) - 13, int(cy) - 6, 6, 2, DRAB[2])
			Px.rect(p, int(cx) - 13, int(cy) - 1, 6, 1, DRAB[0])
			C._rim(p, DRAB[0])
			C._layer_on(im, p)
		_:                # bandit_bomber: lumpy canvas sack, bomb tops poking out
			Px.shaded_ellipse(im, cx - 10.0, cy - 7.0, 2.4, 2.4, P.STONE, 0, 2, false, 0.4)
			Px.shaded_ellipse(im, cx - 13.0, cy - 6.0, 2.2, 2.2, P.STONE, 0, 2, false, 0.4)
			C._seg(im, Vector2(cx - 10, cy - 9.5), Vector2(cx - 9, cy - 12), P.ROPE[0], 1)
			var s := Px.img(CELL, CELL)
			Px.shaded_ellipse(s, cx - 11.0, cy - 0.5, 4.5, 6.0, P.CANVAS, 0, 2, false, 0.5)
			Px.rect(s, int(cx) - 15, int(cy) - 5, 8, 1, P.ROPE[1])
			C._rim(s, P.CANVAS[0])
			C._layer_on(im, s)

## Where a gun's muzzle is.
static func _muzzle(kind: String, q: Dictionary, fh: Vector2) -> Vector2:
	var u := Vector2.from_angle(deg_to_rad(q.get("ta", 0.0)))
	var v := u.orthogonal()
	match kind:
		"rifler": return fh + u * 17.0 + v * 1.0
		"trooper": return fh + u * 14.0
		"machine_gunner": return fh + u * 16.0
		"sniper": return fh + u * 16.0 + v * 0.5
		"rocket_soldier": return fh + u * 13.0
		"bandit_musket": return fh + u * 13.5 + v * 0.8
		"bandit_gunner": return fh + u * 13.0
		"crossbowman": return fh + u * 10.0
	return fh + u * 10.0

static func _v021_tip(kind: String, q: Dictionary, fh: Vector2) -> Vector2:
	var u := Vector2.from_angle(deg_to_rad(q.get("ta", 0.0)))
	match kind:
		"axeman": return fh + u * 13.5 - u.orthogonal() * 5.0
		"engineer": return fh + u * 11.0
		"grenadier", "bandit_bomber":
			var t: Array = _thrown(kind, q, fh)
			if not t.is_empty():
				var g: Vector3 = t[t.size() - 1]
				return Vector2(g.x, g.y)
			return fh
	return _muzzle(kind, q, fh)

## Effects (empty pixels only): fuse sparks, bolt streak, muzzle flash / backblast / smoke, spent cases.
static func _v021_fx(im: Image, kind: String, q: Dictionary, fh: Vector2, fi: int) -> void:
	var u := Vector2.from_angle(deg_to_rad(q.get("ta", 0.0)))
	var v := u.orthogonal()
	match kind:
		"grenadier", "bandit_bomber":
			for g: Vector3 in _thrown(kind, q, fh):
				_fuse_spark(im, Vector2(g.x + 1.5, g.y - g.z - 2.0), fi)
		"crossbowman":
			if q.get("bolt", false):
				C._fx_seg(im, fh + u * 11.0 + v * 1.0, fh + u * 21.0 + v * 1.0, P.WHITE)
				C._fx_seg(im, fh + u * 13.0, fh + u * 19.0, P.WOOL[1])
		"axeman", "engineer":
			pass
		_:
			var m := _muzzle(kind, q, fh)
			if q.get("flash", false):
				_muzzle_flash(im, m, u)
				if kind == "bandit_musket":    # scattershot
					for o: float in [-3.0, 3.0]:
						var p := m + u * 8.0 + v * o
						C._fx_put(im, roundi(p.x), roundi(p.y), P.FIRE[3])
				if kind == "rocket_soldier":    # backblast
					_smoke(im, fh - u * 19.0 + Vector2(0, 3))
					var b := fh - u * 19.0
					for k in 3:
						var p := b - u * float(k)
						C._fx_put(im, roundi(p.x), roundi(p.y), P.FIRE[3] if k == 0 else P.FIRE[2])
			if q.get("smoke", false):
				_smoke(im, m)
			if q.get("casing", false):
				# spent brass flips up out of the breech, clear of the head
				var c1 := fh + u * 6.0 + v * 5.0
				var c2 := fh + u * 8.0 + v * 8.0
				C._fx_put(im, roundi(c1.x), roundi(c1.y), P.BRASS[3])
				C._fx_put(im, roundi(c2.x), roundi(c2.y), P.BRASS[2])

## Down frame: the dropped weapon on the ground behind the body.
static func _v021_down_gear(im: Image, kind: String) -> void:
	match kind:
		"axeman":
			_axe(im, Vector2(40, 42), 184.0)
		"crossbowman":
			_crossbow(im, Vector2(29, 40), -3.0, false)
		"rifler":
			_long_rifle(im, Vector2(25, 41), -3.0)
		"grenadier":
			_bomb(im, Vector2(38, 41), 2.5)
		"trooper":
			_carbine(im, Vector2(27, 41), -3.0)
		"machine_gunner":
			_mg(im, Vector2(26, 41), -3.0, false)
		"sniper":
			_scoped_rifle(im, Vector2(26, 41), -3.0)
		"rocket_soldier":
			_launcher(im, Vector2(31, 40), -3.0, true)
		"engineer":
			_wrench(im, Vector2(31, 41), -8.0)
		"bandit_musket":
			_blunderbuss(im, Vector2(28, 41), -3.0)
		"bandit_bomber":
			_bomb(im, Vector2(37, 41), 3.5)
			_bomb(im, Vector2(43, 41), 3.0)
		_:
			_drum_gun(im, Vector2(27, 40), -3.0)

## Down frame: team-coloured torso marks (belts, webbing) for the soldier kinds.
static func _v021_down_marks(im: Image, kind: String) -> void:
	match kind:
		"rifler":
			for k in 8:
				Px.tint(im, 19 + k, 33 + k, P.STONE[0])
		"grenadier":
			for k in 8:
				Px.tint(im, 19 + k, 33 + k, P.CLOTH_CREAM[3])
				Px.tint(im, 26 - k, 33 + k, P.CLOTH_CREAM[2])
		"machine_gunner":
			for k in 8:
				Px.tint(im, 19 + k, 33 + k, P.BRASS[3] if k % 2 == 0 else P.BRASS[1])
		"axeman":
			for y in range(32, 41):
				Px.tint(im, 17, y, P.METAL[2] if y % 2 == 0 else P.METAL[1])
		_:
			for k in 8:
				Px.tint(im, 19 + k, 33 + k, DRAB[2])
