extends RefCounted
## Army walls, gates and towers (lane army-walls). Code-drawn, Tiny Swords-inspired: a heightmap extruder over a
## padded ground grid (u,v in [-32,31] around the tile centre), drawn north to south in the 3/4 projection
## (screen y = v + origin.y - h), with an owner buffer (world v per pixel) for depth-edge ink, a 1 px INK outline,
## then a crop to the cell. Each cell draws only its own tile's points (the north pad is cleared after the ink,
## the south pad is never drawn), so painter's order (rows north to south) composes seamless runs and correct
## occlusion even between different kinds. Team parts use only the exact KEY ramp.

const WALL_SIZE := Vector2i(32, 56)
const WALL_ORIGIN := Vector2i(16, 40)   # tile centre on the ground; the 32x32 ground footprint is rows 24..55
const TOWER_SIZE := Vector2i(32, 80)
const TOWER_ORIGIN := Vector2i(16, 64)
const KINDS := ["stone_wall", "palisade"]
const KEY := [Color(1, 0, 200.25 / 255.0), Color(1, 0, 210.25 / 255.0), Color(1, 0, 220.25 / 255.0), Color(1, 0, 230.25 / 255.0)]  # team-colour key ramp, dark to light

## mask bits N=1 E=2 S=4 W=8 = connected neighbour; stage 0 intact, 1 damaged.
static func wall(kind: String, mask: int, stage: int) -> Image:
	var b := _B.new(WALL_SIZE.y, WALL_ORIGIN.y)
	if kind == "palisade":
		b.palisade(mask, stage)
	else:
		b.stone(mask, 6, 24, stage, 0)
	return b.finish()

## axis 0 = gate in an E-W running wall (passage N-S), axis 1 = gate in an N-S running wall.
static func gate(axis: int, open: bool) -> Image:
	var b := _B.new(WALL_SIZE.y, WALL_ORIGIN.y)
	b.gate(axis, open)
	return b.finish()

## mask = wall stubs to draw toward neighbours.
static func tower(mask: int, stage: int) -> Image:
	var b := _B.new(TOWER_SIZE.y, TOWER_ORIGIN.y)
	b.tower(mask, stage)
	return b.finish()

class _B extends RefCounted:
	const P = preload("res://game/art/palette.gd")
	const Px = preload("res://game/art/px.gd")
	const TK := [Color(1, 0, 200.25 / 255.0), Color(1, 0, 210.25 / 255.0), Color(1, 0, 220.25 / 255.0), Color(1, 0, 230.25 / 255.0)]
	const G := 64          # grid side, u,v in [-32,31]
	const PAD := 16
	const NONE := -9999
	enum { STONE = 1, MERLON, STAKE, PLANK, METAL, RUBBLE, POLE, FLOOR }
	var ch := 56
	var oy := 40
	var W := 64
	var Hp := 88
	var hm := PackedInt32Array()
	var mt := PackedInt32Array()
	var col := PackedColorArray()
	var own := PackedInt32Array()
	var stage := 0

	func _init(cell_h: int, origin_y: int) -> void:
		ch = cell_h; oy = origin_y; Hp = cell_h + 2 * PAD
		hm.resize(G * G); hm.fill(-1)
		mt.resize(G * G); mt.fill(0)
		col.resize(W * Hp); col.fill(Color(0, 0, 0, 0))
		own.resize(W * Hp); own.fill(NONE)

	## Height at (u,v); outside the grid the edge value continues (arms run on straight).
	func hat(u: int, v: int) -> int:
		return hm[clampi(u, -32, 31) + 32 + (clampi(v, -32, 31) + 32) * G]

	func setp(u: int, v: int, h: int, m: int) -> void:
		if u < -32 or u > 31 or v < -32 or v > 31:
			return
		hm[u + 32 + (v + 32) * G] = h
		mt[u + 32 + (v + 32) * G] = m

	func box(u0: int, v0: int, u1: int, v1: int, h: int, m: int) -> void:
		for v in range(v0, v1 + 1):
			for u in range(u0, u1 + 1):
				setp(u, v, h, m)

	## Hub |u|,|v| < hw (centred, even width) plus arms per mask, all at height h.
	func plan(mask: int, hw: int, h: int, m: int) -> void:
		box(-hw, -hw, hw - 1, hw - 1, h, m)
		if mask & 1: box(-hw, -32, hw - 1, -hw, h, m)
		if mask & 4: box(-hw, hw - 1, hw - 1, 31, h, m)
		if mask & 8: box(-32, -hw, -hw, hw - 1, h, m)
		if mask & 2: box(hw - 1, -hw, 31, hw - 1, h, m)

	## Crenellation: rim points (within 2 px of the outside) on a period-8 pattern rise +4.
	func merlons(base: int, m_from: int) -> void:
		var src := hm.duplicate()
		for v in range(-32, 32):
			for u in range(-32, 32):
				var i := u + 32 + (v + 32) * G
				if src[i] != base or mt[i] != m_from:
					continue
				var hr := _src_at(src, u, v - 1) < base or _src_at(src, u, v + 1) < base \
					or _src_at(src, u, v - 2) < base or _src_at(src, u, v + 2) < base
				var vr := _src_at(src, u - 1, v) < base or _src_at(src, u + 1, v) < base \
					or _src_at(src, u - 2, v) < base or _src_at(src, u + 2, v) < base
				if not hr and not vr:
					for dv in range(-2, 3):
						for du in range(-2, 3):
							if _src_at(src, u + du, v + dv) < base:
								hr = true; vr = true
				if (hr and posmod(u, 8) < 4) or (vr and posmod(v, 8) < 4):
					hm[i] = base + 4; mt[i] = MERLON

	func _src_at(src: PackedInt32Array, u: int, v: int) -> int:
		return src[clampi(u, -32, 31) + 32 + (clampi(v, -32, 31) + 32) * G]

	func stone(mask: int, hw: int, h: int, st: int, salt: int) -> void:
		stage = st
		plan(mask, hw, h, STONE)
		merlons(h, STONE)
		if st == 1:
			bites(hw, salt)

	## Damage: 3 round bites into the crest within |u|,|v| <= 10, rubble south of the wall.
	func bites(hw: int, salt: int) -> void:
		for k in 3:
			var cu := (Px.hash3(k, salt, 11) % 17) - 8
			var cv := (Px.hash3(k, salt, 12) % 9) - 4
			if hat(cu, cv) < 6:
				cu = (Px.hash3(k, salt, 13) % 9) - 4; cv = 0
			for v in range(cv - 5, cv + 6):
				for u in range(cu - 5, cu + 6):
					var d := absi(u - cu) + absi(v - cv)
					if absi(u) > 10 or absi(v) > 10 or d > 6:
						continue
					var hh := hat(u, v)
					if hh > 6:
						setp(u, v, maxi(10, hh - (7 - d) * 2 + 1), STONE)
		for k in 7:
			var ru := (Px.hash3(k, salt, 21) % 21) - 10
			var rv := hw + 1 + Px.hash3(k, salt, 22) % 3
			if hat(ru, rv) < 0 and rv <= 13:
				setp(ru, rv, 1 + Px.hash3(k, salt, 23) % 2, RUBBLE)
				if hat(ru + 1, rv) < 0: setp(ru + 1, rv, 1, RUBBLE)

	func palisade(mask: int, st: int) -> void:
		stage = st
		plan(mask, 3, 1, STAKE)
		for v in range(-32, 32):
			for u in range(-32, 32):
				if hat(u, v) < 0:
					continue
				var ns := absi(u + 0) <= 3 and absi(v) > 3 or (absi(u) <= 3 and mask & 5 != 0 and mask & 10 == 0)
				var idx := posmod(v if ns else u, 4)
				var h: int = [15, 18, 21, 18][idx]
				var cross := absi(u * 2 + 1) if not ns else absi(v * 2 + 1)
				if ns: cross = absi(u * 2 + 1)
				h -= 1 if cross >= 5 else 0
				if st == 1 and absi(u) <= 10 and absi(v) <= 10:
					var stake := (v if ns else u) - idx
					if Px.hash3(stake, 7, 31) % 3 == 0:
						h = 7 + Px.hash3(stake, 7, 32) % 5
				setp(u, v, h, STAKE)
		if st == 1:
			for k in 4:
				var ru := (Px.hash3(k, 3, 41) % 19) - 9
				var rv := 5 + Px.hash3(k, 3, 42) % 4
				if hat(ru, rv) < 0: setp(ru, rv, 1, RUBBLE)

	func gate(axis: int, open: bool) -> void:
		if axis == 0:
			plan(2 | 8, 6, 24, STONE)
			box(-6, -6, 5, 5, 24, STONE)
			merlons(24, STONE)
			box(-13, -7, -8, 6, 30, STONE)
			box(7, -7, 12, 6, 30, STONE)
			for s: int in [-13, 7]:
				for u in range(s, s + 6, 2):
					setp(u, -7, 33, MERLON); setp(u, 6, 33, MERLON)
		else:
			plan(1 | 4, 6, 24, STONE)
			merlons(24, STONE)
			box(-7, -13, 6, -8, 30, STONE)
			box(-7, 7, 6, 12, 30, STONE)
			for s: int in [-13, 7]:
				for v in range(s, s + 6, 2):
					setp(-7, v, 33, MERLON); setp(6, v, 33, MERLON)
			box(-6, -7, 5, 6, -1, 0)
			if open:
				box(-6, -7, -3, -7, 16, PLANK); box(2, 6, 5, 6, 16, PLANK)
			else:
				box(-2, -7, 1, 6, 18, PLANK)
		_gate_axis = axis; _gate_open = open

	var _gate_axis := -1
	var _gate_open := false

	func tower(mask: int, st: int) -> void:
		stage = st
		plan(mask, 6, 24, STONE)
		merlons(24, STONE)
		box(-11, -11, 10, 10, 44, STONE)
		box(-9, -9, 8, 8, 44, FLOOR)
		merlons(44, STONE)
		if st == 1:
			for k in 3:
				var cu := (Px.hash3(k, 5, 51) % 18) - 9
				for v in range(-11, 11):
					for u in range(cu - 3, cu + 3):
						var hh := hat(u, v)
						if absi(u) <= 11 and hh >= 44 and (v >= 7 or v <= -9 or absi(u) >= 9):
							setp(u, v, hh - 5 - (3 - absi(u - cu)) * 2, MERLON)
		setp(0, 0, 63 if st == 0 else 56, POLE)

	# --- render ------------------------------------------------------------------------------------------

	func finish() -> Image:
		for v in range(-32, 16):
			for u in range(-32, 32):
				var H := hat(u, v)
				if H < 0:
					continue
				var hs := 0 if v == 15 else maxi(0, mini(hat(u, v + 1), H))
				var m := mt[u + 32 + (v + 32) * G]
				var x := u + 16 + PAD
				for h in range(hs, H):
					_put(x, v + oy + PAD - h, v, shade(m, u, v, h, false, H))
				_put(x, v + oy + PAD - H, v, shade(m, u, v, H, true, H))
		decals()
		# Everything below works on the flat buffers and only touches the Image for the pixels it keeps (the old
		# per-pixel get_pixel/set_pixel passes over the whole padded canvas were most of the bake time).
		# Only the cropped cell [PAD, PAD+32) x [PAD, PAD+ch) is output; its 4-neighbours are always inside the
		# padded canvas, so no bounds checks are needed.
		# depth-edge ink: a pixel whose 4-neighbour is 3+ rows nearer becomes ink.
		var ink := PackedByteArray(); ink.resize(W * Hp)
		for y in range(1, Hp - 1):
			var row := y * W
			for x in range(1, W - 1):
				var i := row + x
				var o := own[i]
				if o == NONE: continue
				var t := o + 3
				if own[i + 1] >= t or own[i - 1] >= t or own[i + W] >= t or own[i - W] >= t:
					ink[i] = 1
		var out := Px.img(32, ch)
		var keep := PackedByteArray(); keep.resize(32 * ch)
		for y in range(PAD, PAD + ch):
			var row := y * W
			for x in range(PAD, PAD + 32):
				var i := row + x
				var o := own[i]
				var filled := o != NONE
				var c: Color
				if filled:
					c = P.INK if ink[i] == 1 else col[i]
				elif own[i + 1] != NONE or own[i - 1] != NONE or own[i + W] != NONE or own[i - W] != NONE:
					c = P.INK   # the 1 px outline
				else:
					continue
				# north pad: the north neighbour draws its own tile; keep only ink that edges our own tile.
				if o < -16:
					if filled and ink[i] == 0:
						continue
					if not (own[i + 1] >= -16 or own[i - 1] >= -16 or own[i + W] >= -16 or own[i - W] >= -16):
						continue
				out.set_pixel(x - PAD, y - PAD, c)
				keep[x - PAD + (y - PAD) * 32] = 1
		# drop shadow toward the bottom-right, only on empty ground pixels of this tile.
		for v in range(-16, 16):
			for u in range(-16, 16):
				var y := v + oy
				if y >= ch or keep[u + 16 + y * 32] == 1:
					continue
				var hit := 0
				for d in range(1, 4):
					if hat(u - d, v - d + 1) >= 3 or hat(u - d, v) >= 3: hit += 1
				if hit > 0:
					Px.put(out, u + 16, y, P.SHADOW if hit > 1 else Color(P.SHADOW.r, P.SHADOW.g, P.SHADOW.b, P.SHADOW.a * 0.6))
		return out

	func _put(x: int, y: int, v: int, c: Color) -> void:
		if x < 0 or y < 0 or x >= W or y >= Hp:
			return
		col[x + y * W] = c
		own[x + y * W] = v

	## Face/top override on the visible pixel of column (u, vf) at height h.
	func dec(u: int, vf: int, h: int, c: Color) -> void:
		var x := u + 16 + PAD
		var y := vf + oy + PAD - h
		if x >= 0 and y >= 0 and x < W and y < Hp and own[x + y * W] == vf:
			col[x + y * W] = c

	func shade(m: int, u: int, v: int, h: int, top: bool, H: int) -> Color:
		var r := Px.hash3(posmod(u, 32), posmod(v, 32), h * 7 + m)
		if m == STONE or m == MERLON or m == RUBBLE:
			if top:
				if hat(u, v - 1) < H or hat(u - 1, v) < H: return P.STONE[4]
				if hat(u, v + 1) < H or hat(u + 1, v) < H: return P.STONE[2]
				if m == RUBBLE: return P.STONE[3]
				return P.STONE[4] if r % 13 == 0 else (P.STONE[2] if r % 17 == 0 else P.STONE[3])
			if h == 0: return P.STONE[0]
			if m == RUBBLE: return P.STONE[1]
			var course := h / 4
			if h % 4 == 3 or posmod(u + (course % 2) * 4, 8) == 0: return P.STONE[1]
			if stage == 1 and r % 9 == 0 and h < H - 2: return P.INK_SOFT
			if h == 1: return P.STONE[1]
			return P.STONE[3] if (h % 4 == 2 and posmod(u + (course % 2) * 4, 8) == 1) else P.STONE[2]
		if m == STAKE:
			var ns := hat(u, v - 1) >= 0 and hat(u, v + 1) >= 0 and (hat(u - 4, v) < 0 or hat(u + 4, v) < 0)
			var idx := posmod(v if ns else u, 4)
			if top:
				if stage == 1 and H < 13: return P.WOOD[4] if r % 2 == 0 else P.WOOD[3]
				return [P.WOOD[1], P.WOOD[4], P.WOOD[4], P.WOOD[3]][idx]
			if h == 5 or h == 6 or h == 13: return P.ROPE[1] if h != 6 else P.ROPE[0]
			if h == 0: return P.WOOD[0]
			return [P.WOOD[0], P.WOOD[3], P.WOOD[2], P.WOOD[1]][idx]
		if m == PLANK or m == FLOOR:
			if top: return P.PLANK[3] if posmod(u, 4) != 0 else P.PLANK[1]
			return P.PLANK[1] if posmod(u, 3) == 0 else P.PLANK[2]
		if m == POLE:
			return P.WOOD[3] if top else P.WOOD[1]
		return P.STONE[2]

	func decals() -> void:
		if _gate_axis == 0:
			for u in range(-6, 6):
				for h in range(0, 31):
					var arch := h < 17 or (h < 19 and absi(u * 2 + 1) < 9)
					if arch:
						var c: Color = P.INK_SOFT
						if _gate_open:
							if u <= -5 or u >= 4: c = P.PLANK[2] if u == -6 or u == 5 else P.PLANK[1]
						else:
							c = P.PLANK[2] if posmod(u, 3) != 0 else P.PLANK[1]
							if h == 4 or h == 12: c = P.METAL[2]
							if h == 0: c = P.PLANK[0]
						dec(u, 5, h, c)
			_banner(-2, 5, 26, 5)
		elif _gate_axis == 1:
			_banner(-3, 12, 26, 7)
		elif hat(0, 0) >= 44:
			for u in range(-3, 3):
				for h in range(0, 12):
					if h < 10 or absi(u * 2 + 1) < 5:
						dec(u, 10, h, P.INK_SOFT if (u == -3 or u == 2) else (P.PLANK[2] if posmod(u, 2) == 0 else P.PLANK[1]))
			for h in range(28, 34):
				dec(0, 10, h, P.INK); dec(-1, 10, h, P.INK)
			_banner(-9, 10, 38, 12)
			_banner(5, 10, 38, 12)
			_pennant()
		if stage == 1:
			for k in 2:
				var cu := (Px.hash3(k, 9, 61) % 16) - 8
				var vf := 5 if hat(cu, 5) >= 10 else (10 if hat(cu, 10) >= 40 else -99)
				if vf == -99: continue
				var u := cu
				for h in range(2, 16):
					dec(u, vf, h, P.INK_SOFT)
					u += 1 if Px.hash3(k, h, 62) % 3 == 0 else 0

	## Hanging KEY banner on the face of row vf: left column u0, top at height htop, length n.
	func _banner(u0: int, vf: int, htop: int, n: int) -> void:
		for i in n:
			var h := htop - i
			for j in 4:
				var c: Color = TK[3] if j == 0 else (TK[2] if j < 3 else TK[1])
				if i == 0: c = P.BRASS[2]
				if i == n - 1 and (j == 1 or j == 2): continue
				if i == n - 2 and j == 1 + (n % 2): continue
				if i == 2 and (j == 1 or j == 2): c = P.WHITE if stage == 0 else TK[0]
				dec(u0 + j, vf, h, c)

	## Pennant flying right from the pole tip (screen space; owner = the pole's v so it inks against the crown).
	func _pennant() -> void:
		var x0 := 16 + PAD + 1
		var ytop := oy + PAD - hat(0, 0) + 2
		var n := 9 if stage == 0 else 5
		for i in n:
			var hgt := 5 - (i * 5) / n
			for j in hgt:
				var y := ytop + j + i / 3
				var c: Color = TK[3] if j == 0 else (TK[2] if j < hgt - 1 else TK[0])
				if stage == 1 and (i + j) % 3 == 0 and i > 2: continue
				_put(x0 + i, y, 0, c)
