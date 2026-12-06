extends RefCounted
## Lane families: the CHILD and ELDER looks (sim/families.gd: a.ls = ADULT 0 / CHILD 1 / ELDER 2; people
## stay unnamed). Same style and helpers as recipes/characters.gd: parts laid on with 1 px INK seams, one
## silhouette outline pass, every frame faces RIGHT, no baked shadow. Same animation set as the colonist
## (idle, walk, chop, carry), so colony_view's colonist_anim() works unchanged.
##   child/*  32x32 cell, origin (16, 29): about 2/3 of an adult's height. Big head on a small body, short
##            legs, a linen smock with a teal sash, a tuft of hair. Idle has a little hop; walk takes quicker
##            steps (12 fps); "chop" is a jump with the arms up (children have no job, it only shows if one
##            ever gets a work task); "carry" hugs a small bundle.
##   elder/*  48x48 cell, origin (24, 42), exactly like the colonist: white thinning hair, white brows and
##            moustache, a stoop (shoulders 1 px and the head 2 px forward, the head 1 px lower) and a walking
##            stick in idle and walk. Anim speeds follow the sim: idle/walk/carry at 75 % (ELDER_WALK_PCT),
##            chop at 70 % (ELDER_WORK_PCT).
## colony_view swaps a colonist's set with dress() (one line in _update_agent) when its life stage changes.

const P = preload("res://game/art/palette.gd")
const Px = preload("res://game/art/px.gd")
const C = preload("res://game/art/recipes/characters.gd")
const Families = preload("res://sim/families.gd")

const KINDS := ["colonist", "child", "elder"]   # index = the sim's life stage (Families.ADULT, CHILD, ELDER)
const KID_CELL := 32
const KID_ORIGIN := Vector2i(16, 29)
const ELDER_WALK := Families.ELDER_WALK_PCT / 100.0   # the sim's elder speeds drive the anim speeds
const ELDER_WORK := Families.ELDER_WORK_PCT / 100.0
const SMOCK := P.CLOTH_CREAM
const WHITE_HAIR := P.WOOL
const STICK_HAND := Vector2(8, 2)              # elder's near hand on the stick, from the torso centre
const CLEAR := Color(0, 0, 0, 0)

static func build(s, _seed: int) -> void:
	_child(s)
	_elder(s)

## Give colonist sprite `n` the look of agent `a`'s life stage. Called every frame per colonist; only does
## work when the stage changed (born a child, grew up, grew old): swaps the SpriteFrames, keeps the
## current animation, resets the foot-point offset (the child cell is smaller) and colony_view's facing cache.
static func dress(art, n: AnimatedSprite2D, a: Dictionary) -> void:
	var kind: String = KINDS[clampi(int(a.get("ls", 0)), 0, 2)]
	if n.get_meta("kind", "") == kind or not art.has(kind + "/idle"):
		return
	var cur := n.animation
	n.sprite_frames = art.frames_for(kind)
	n.set_meta("kind", kind)
	n.remove_meta("face")
	n.offset = -Vector2(art.origin(kind + "/idle"))
	n.play(cur if n.sprite_frames.has_animation(cur) else &"idle")

# --- Child ------------------------------------------------------------------------------------------

static func _head_kid(blink: bool) -> Image:
	var im := Px.img(16, 16)
	var cx := 7.5
	var cy := 9.0
	var ix := 7
	var iy := 9
	Px.shaded_ellipse(im, cx, cy, 5.9, 5.0, P.SKIN, 1, 3, false, 0.7)
	Px.rect(im, ix - 2, iy + 1, 1, 2, P.SKIN[2])                 # ear
	var hair := Px.img(16, 16)
	Px.shaded_ellipse(hair, cx - 0.5, cy - 1.0, 6.5, 5.4, P.HAIR, 0, 3, false, 0.35)
	hair.fill_rect(Rect2i(ix - 1, iy - 1, 10, 10), CLEAR)         # face open at the front
	hair.fill_rect(Rect2i(0, iy + 3, 16, 8), CLEAR)
	hair.fill_rect(Rect2i(ix - 2, iy + 1, 1, 2), CLEAR)           # ear peeks out
	Px.rect(hair, ix, iy - 1, 2, 1, P.HAIR[1])                    # fringe
	Px.rect(hair, ix + 3, iy - 1, 2, 1, P.HAIR[2])
	Px.paste(im, hair, 0, 0)
	Px.rect(im, ix - 1, iy - 7, 2, 1, P.HAIR[2])                  # tuft sticking up from the crown
	Px.rect(im, ix, iy - 8, 1, 1, P.HAIR[2])
	Px.rect(im, ix - 3, iy - 5, 2, 1, P.HAIR[3])                  # highlight
	C._eyes(im, ix + 2, iy + 1, blink)
	Px.rect(im, ix + 5, iy + 3, 1, 1, P.SKIN[3].lerp(P.BERRY[3], 0.55))   # rosy cheek
	return im

## One child frame. Pose keys (all optional): by body bob (+down), hb head bob (default by), jy whole-figure
## lift (-up, a hop), lean, sq squash, fl / bl near / far leg [dx, lift], fh / bh hands from the torso centre,
## blink, bundle (hugs a small bundle).
static func _kid(heads: Dictionary, q: Dictionary) -> Image:
	var im := Px.img(KID_CELL, KID_CELL)
	var jy: int = q.get("jy", 0)
	var by: int = q.get("by", 0) + jy
	var hb: int = q.get("hb", q.get("by", 0)) + jy
	var sq: int = q.get("sq", 0)
	var cx: float = 16.0 + q.get("lean", 0)
	var cy := 22.5 + by
	var c := Vector2(cx, cy)
	var fl: Array = q.get("fl", [0, 0])
	var bl: Array = q.get("bl", [0, 0])
	var fh: Vector2 = c + q.get("fh", Vector2(4, 1))
	var bh: Vector2 = c + q.get("bh", Vector2(-5, 1))
	var L := Px.img(KID_CELL, KID_CELL)
	_kid_arm(L, Vector2(cx - 2.5, cy - 2.0), bh, SMOCK[1], P.SKIN[1])
	C._layer_on(im, L)
	L = Px.img(KID_CELL, KID_CELL)
	_kid_leg(L, 13 + bl[0], 25 + by, 28 + jy - bl[1], P.LEATHER[0], P.LEATHER[1])
	C._layer_on(im, L)
	L = Px.img(KID_CELL, KID_CELL)
	_kid_leg(L, 16 + fl[0], 25 + by, 28 + jy - fl[1], P.LEATHER[1], P.LEATHER[2])
	C._layer_on(im, L)
	L = Px.img(KID_CELL, KID_CELL)
	_kid_torso(L, cx, cy, sq)
	C._layer_on(im, L)
	var head: Image = heads["blink" if q.get("blink", false) else "open"]
	L = Px.img(KID_CELL, KID_CELL)
	L.blit_rect(head, Rect2i(Vector2i.ZERO, head.get_size()), Vector2i(int(cx) - 7, 7 + hb))
	C._layer_on(im, L)
	if q.get("bundle", false):
		L = Px.img(KID_CELL, KID_CELL)
		_bundle(L, cx + 1.0, cy - 3.0)
		C._layer_on(im, L)
	L = Px.img(KID_CELL, KID_CELL)
	_kid_arm(L, Vector2(cx + 2.0, cy - 2.0), fh, SMOCK[2], P.SKIN[2])
	C._layer_on(im, L)
	C._ink(im)
	return im

static func _kid_arm(im: Image, s: Vector2, h: Vector2, sleeve: Color, skin: Color) -> void:
	C._seg(im, s, h, sleeve, 2)
	Px.rect(im, roundi(h.x) - 1, roundi(h.y) - 1, 2, 2, skin)

static func _kid_leg(im: Image, x: int, top: int, bottom: int, base: Color, hi: Color) -> void:
	Px.rect(im, x, top, 2, bottom - top + 1, base)
	Px.rect(im, x, top, 1, bottom - top, hi)
	Px.rect(im, x, bottom, 3, 1, base)                           # shoe, toe forward

static func _kid_torso(im: Image, cx: float, cy: float, sq: int) -> void:
	Px.shaded_ellipse(im, cx, cy, 4.8 + sq * 0.5, 3.6 - sq * 0.4, SMOCK, 1, 3, false, 0.6)
	var ix := int(cx)
	var iy := int(cy)
	Px.rect(im, ix - 4, iy + 2, 9, 1, SMOCK[1])                  # flared hem of the smock
	C._rim(im, SMOCK[0])
	for x in range(ix - 6, ix + 7):                              # teal sash: the colony's colour
		Px.tint(im, x, iy + 1, P.CLOTH_TEAL[2])
	Px.rect(im, ix - 1, iy - 3, 3, 1, SMOCK[3])                  # collar

static func _bundle(im: Image, cx: float, y: float) -> void:
	var x0 := int(cx) - 1
	var iy := int(y)
	Px.rect(im, x0, iy, 7, 4, P.CANVAS[2])
	Px.rect(im, x0, iy, 7, 1, P.CANVAS[3])
	Px.rect(im, x0, iy + 3, 7, 1, P.CANVAS[1])
	Px.rect(im, x0 + 3, iy, 1, 4, P.ROPE[1])                     # tie

static func _kid_frames(heads: Dictionary, poses: Array) -> Array[Image]:
	var out: Array[Image] = []
	for q: Dictionary in poses:
		out.append(_kid(heads, q))
	return out

## Hop (6 frames): crouch, push off, top with the arms up, fall, land squashed, stand.
static func _hop() -> Array:
	return [
		{"by": 1, "sq": 1, "fh": Vector2(3, 2), "bh": Vector2(-4, 2)},
		{"jy": -2, "by": -1, "fh": Vector2(4, -5), "bh": Vector2(-4, -5), "fl": [0, 1], "bl": [0, 1]},
		{"jy": -3, "by": -1, "fh": Vector2(4, -6), "bh": Vector2(-4, -6), "fl": [1, 1], "bl": [-1, 1]},
		{"jy": -1, "fh": Vector2(5, -2), "bh": Vector2(-5, -2)},
		{"by": 1, "sq": 1, "fh": Vector2(5, 1), "bh": Vector2(-5, 1)},
		{},
	]

const KID_FL := [[1, 0], [1, 0], [0, 0], [-1, 0], [0, 1], [0, 1]]
const KID_BL := [[-1, 0], [0, 1], [0, 1], [1, 0], [1, 0], [0, 0]]

static func _kid_walk(i: int) -> Dictionary:
	var sw: int = C.WALK_SW[i]
	return {"fl": KID_FL[i], "bl": KID_BL[i], "by": C.WALK_BY[i], "hb": C.WALK_HB[i],
		"fh": Vector2(4 + sw, 1 - maxi(sw, 0)), "bh": Vector2(-5 - sw, 1 - maxi(-sw, 0))}

static func _child(s) -> void:
	var heads := {"open": _head_kid(false), "blink": _head_kid(true)}
	# idle: 1 s of breathing (like the adult), then a little hop
	var poses: Array = []
	for i in 10:
		poses.append({"by": C.IDLE_BY[i % 6], "hb": C.IDLE_HB[i % 6], "blink": i == 4})
	poses.append_array(_hop())
	s.add_anim("child/idle", _kid_frames(heads, poses), C.FPS, true, KID_ORIGIN)
	poses = []
	for i in 6:
		poses.append(_kid_walk(i))
	s.add_anim("child/walk", _kid_frames(heads, poses), C.FPS * 1.2, true, KID_ORIGIN)
	s.add_anim("child/chop", _kid_frames(heads, _hop()), C.FPS, true, KID_ORIGIN)
	poses = []
	for i in 6:
		var q := _kid_walk(i)
		q["fh"] = Vector2(5, -1)
		q["bundle"] = true
		poses.append(q)
	s.add_anim("child/carry", _kid_frames(heads, poses), C.FPS * 1.2, true, KID_ORIGIN)

# --- Elder ------------------------------------------------------------------------------------------

static func _head_elder(blink: bool) -> Image:
	var im := Px.img(20, 20)
	var cx := 10.5                 # 1 px further forward than the colonist's head: the stoop carries it out
	var cy := 11.5
	var ix := 10
	var iy := 11
	Px.shaded_ellipse(im, cx, cy, 8.0, 6.9, P.SKIN, 1, 3, false, 0.7)
	Px.rect(im, ix - 2, iy + 1, 2, 2, P.SKIN[2])                 # ear
	Px.rect(im, ix - 1, iy + 2, 1, 1, P.SKIN[1])
	# white hair combed back: the colonist's mop shape in grey-white, a higher forehead, no fringe
	var hair := Px.img(20, 20)
	Px.shaded_ellipse(hair, cx - 0.6, cy - 1.2, 8.7, 7.2, WHITE_HAIR, 0, 2, false, 0.35)
	hair.fill_rect(Rect2i(ix - 1, iy - 3, 13, 14), CLEAR)         # face
	hair.fill_rect(Rect2i(ix + 2, iy - 6, 10, 3), CLEAR)          # receding: bare forehead up to the crown
	hair.fill_rect(Rect2i(0, iy + 5, 20, 10), CLEAR)
	hair.fill_rect(Rect2i(ix - 2, iy + 1, 2, 2), CLEAR)           # ear
	Px.paste(im, hair, 0, 0)
	Px.rect(im, ix - 4, iy - 7, 4, 1, WHITE_HAIR[3])              # combed-back strands: light on the crown,
	Px.rect(im, ix - 6, iy - 4, 3, 1, WHITE_HAIR[3])
	Px.rect(im, ix - 5, iy - 1, 3, 1, WHITE_HAIR[0])              # grey lower down
	Px.rect(im, ix - 7, iy + 1, 2, 1, WHITE_HAIR[1])
	Px.rect(im, ix + 2, iy - 1, 2, 1, WHITE_HAIR[1])              # bushy white brows
	Px.rect(im, ix + 5, iy - 1, 3, 1, WHITE_HAIR[1])
	C._eyes(im, ix + 3, iy + 1, blink)
	Px.rect(im, ix + 5, iy + 4, 4, 1, WHITE_HAIR[2])              # moustache
	Px.rect(im, ix + 6, iy + 5, 2, 1, WHITE_HAIR[1])
	return im

## Stoop: shoulders and head 1 px forward (lean), head 1 px lower; the head image adds 1 more px forward.
static func _stoop(q: Dictionary) -> Dictionary:
	q["hb"] = q.get("hb", q.get("by", 0)) + 1
	q["lean"] = q.get("lean", 0) + 1
	return q

## Walking stick in the near hand, planted on the ground, drawn over the finished (inked) frame.
static func _stick(im: Image, q: Dictionary) -> void:
	var hand: Vector2 = Vector2(24 + q.get("lean", 0), 33 + q.get("by", 0)) + q["fh"]
	var L := Px.img(C.CELL, C.CELL)
	var top := hand + Vector2(-1.0, -3.0)
	C._seg(L, top, Vector2(hand.x + 2.0, 41.0), P.WOOD[2], 2)
	Px.rect(L, roundi(top.x) - 1, roundi(top.y) - 1, 3, 2, P.WOOD[3])   # knob
	Px.outline(L, P.INK)
	var r := L.get_used_rect()
	im.blend_rect(L, r, r.position)
	var hx := roundi(hand.x)
	var hy := roundi(hand.y)
	Px.rect(im, hx - 1, hy - 1, 3, 3, P.SKIN[2])                  # the hand grips it
	Px.rect(im, hx - 1, hy - 1, 2, 1, P.SKIN[3])

static func _elder_frames(heads: Dictionary, poses: Array, stick: bool) -> Array[Image]:
	var out: Array[Image] = []
	for q: Dictionary in poses:
		var im: Image = C._person("colonist", heads, q)
		if stick:
			_stick(im, q)
		out.append(im)
	return out

static func _elder(s) -> void:
	var heads := {"open": _head_elder(false), "blink": _head_elder(true)}
	var poses: Array = []
	for i in 6:
		poses.append(_stoop({"by": C.IDLE_BY[i], "hb": C.IDLE_HB[i], "blink": i == 4, "fh": STICK_HAND}))
	s.add_anim("elder/idle", _elder_frames(heads, poses, true), C.FPS * ELDER_WALK, true, C.ORIGIN)
	poses = []
	for i in 6:
		var q := _stoop(C._walk_pose(i))
		q["fh"] = STICK_HAND + Vector2(C.WALK_SW[i], 0)
		poses.append(q)
	s.add_anim("elder/walk", _elder_frames(heads, poses, true), C.FPS * ELDER_WALK, true, C.ORIGIN)
	# chop: the colonist's swing (characters.gd _colonist), stooped, at 70 %
	poses = [
		{"tool": "axe", "ta": -45.0, "fh": Vector2(6, -1)},
		{"tool": "axe", "ta": -155.0, "fh": Vector2(-2, -12), "by": -1, "hb": -1, "lean": -1, "back": true,
			"bh": Vector2(-5, -1)},
		{"tool": "axe", "ta": -60.0, "fh": Vector2(6, -8), "lean": 1, "smear": [-165.0, -62.0, 19.0, 5.0]},
		{"tool": "axe", "ta": 15.0, "fh": Vector2(7, -1), "lean": 2, "by": 1, "hb": 1, "sq": 1, "hit": true,
			"fl": [1, 0], "bl": [-1, 0]},
		{"tool": "axe", "ta": 5.0, "fh": Vector2(6, 0), "lean": 1, "hb": 1},
		{"tool": "axe", "ta": -25.0, "fh": Vector2(4, -2)},
	]
	for q: Dictionary in poses:
		_stoop(q)
	s.add_anim("elder/chop", _elder_frames(heads, poses, false), C.FPS * ELDER_WORK, true, C.ORIGIN)
	# carry: a log overhead like the colonist's, stooped, at 75 %
	poses = []
	for i in 6:
		var q := _stoop(C._walk_pose(i))
		q["fh"] = Vector2(8, -17); q["fe"] = Vector2(10, -7)
		q["bh"] = Vector2(-9, -17); q["be"] = Vector2(-11, -7)
		q["log"] = true
		q["lb"] = C.WALK_HB[i] + 1
		poses.append(q)
	s.add_anim("elder/carry", _elder_frames(heads, poses, false), C.FPS * ELDER_WALK, true, C.ORIGIN)
