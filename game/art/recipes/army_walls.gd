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
	enum { STONE = 1, MERLON, STAKE, PLANK, METAL, RUBBLE, POLE, FLOOR, LOG, DOOR, PAVE }
	var ch := 56
	var oy := 40
	var W := 64
	var Hp := 88
	var hm := PackedInt32Array()
	var mt := PackedInt32Array()
	var col := PackedColorArray()
	var own := PackedInt32Array()
	var stage := 0
	var _mask := 0
	var _kind := ""
	var _notch := [0, 0]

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
		stage = st; _mask = mask; _kind = "stone"
		plan(mask, hw, h, STONE)
		merlons(h, STONE)
		if st == 1:
			bites(mask, hw, h, salt * 16 + mask)

	## True when the piece runs E-W (or is a lone pillar): its long south face is the one the viewer sees.
	func _ew(mask: int) -> bool:
		return (mask & 10) != 0 or (mask & 5) == 0

	## Damage: two chunky notches knocked out of the crest across the run, each a flat 5 px bite 8 deep with
	## 2 px shoulders 4 deep; the crest between them drops 2 and every merlon over the broken span goes, so no
	## thin spire is left standing. Each notch has a rubble heap at the wall foot below it; the cracks are decals.
	func bites(mask: int, hw: int, h: int, salt: int) -> void:
		var ew := _ew(mask)
		for k in 2:
			_notch[k] = (-6 if k == 0 else 5) + Px.hash3(k, salt, 11) % 3 - 1
		for t in range(_notch[0] - 4, _notch[1] + 5):
			var dn := mini(absi(t - _notch[0]), absi(t - _notch[1]))
			var dep := 8 if dn <= 2 else (4 if dn <= 4 else 2)
			for w in range(-hw, hw):
				var uu := t if ew else w
				var vv := w if ew else t
				var hh := hat(uu, vv)
				if hh >= h - 2:
					setp(uu, vv, mini(hh, h - dep), STONE)
		for k in 2:
			_heap(_notch[k], hw, ew, k)

	## A rubble heap against the wall foot: four fallen blocks (a 3x2 block 3 high on the wall, a 3x1 block 2 high,
	## a 2x2 slab and a pebble out front), mirrored for k 1. South of the face at v = hw for an E-W run, west (k 0)
	## or east (k 1) of the side for an N-S run. Each block stands on the ground, so it reads grounded.
	const _HEAP := [[-3, -1, 0, 1, 3], [1, 3, 0, 0, 2], [0, 1, 1, 2, 1], [3, 3, 2, 2, 1]]

	func _heap(c: int, hw: int, ew: bool, k: int) -> void:
		for b in _HEAP:
			for dd in range(b[0], b[1] + 1):
				var d: int = dd if k == 0 else -dd
				for r in range(b[2], b[3] + 1):
					var uu: int = c + d if ew else (-hw - 1 - r if k == 0 else hw + r)
					var vv: int = hw + r if ew else c + d
					if hat(uu, vv) < 0 and absi(vv) <= 15 and absi(uu) <= 15:
						setp(uu, vv, b[4], RUBBLE)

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
		_mask = mask
		if st == 1:
			# two broken stakes lying at the foot of the run: south of an E-W run, beside an N-S run.
			var ew := _ew(mask)
			for k in 2:
				var c := (-8 if k == 0 else 3) + Px.hash3(k, 3, 41) % 3
				for i in 6:
					for t in 2:
						var uu := c + i if ew else (-5 + t if k == 0 else 3 + t)
						var vv := 3 + t if ew else c + i - 1
						if hat(uu, vv) < 0 and absi(vv) <= 15:
							setp(uu, vv, 2, LOG)

	func gate(axis: int, open: bool) -> void:
		_kind = "gate"
		if axis == 0:
			# E-W wall broken by an open gap between two pillars; the paved passage runs N-S through it, so the
			# ground beyond shows through the gap. Closed = a plank door set in the gap; open = the two leaves
			# swung back against the pillars.
			plan(2 | 8, 6, 24, STONE)
			box(-7, -6, 6, 5, -1, 0)
			merlons(24, STONE)
			box(-13, -7, -8, 6, 30, STONE)
			box(7, -7, 12, 6, 30, STONE)
			for s: int in [-13, 7]:
				for u in range(s, s + 6, 2):
					setp(u, -7, 33, MERLON); setp(u, 6, 33, MERLON)
			box(-7, -8, 6, 7, 0, PAVE)
			if open:
				box(-7, -7, -6, -2, 18, DOOR); box(5, -7, 6, -2, 18, DOOR)
			else:
				box(-7, -1, 6, 0, 19, DOOR)
		else:
			# N-S wall: an E-W passage can never show inside the wall column (the wall south of it covers that
			# ground), so the gate is a gatehouse block across the wall, wider than it, with the door on its visible
			# south face, a paved forecourt and the road crossing the wall line below it.
			plan(1, 6, 24, STONE)
			merlons(24, STONE)
			box(-6, -6, 5, 5, -1, 0)
			box(-14, -3, 13, 2, 0, PAVE)
			box(-9, -6, 8, -4, 0, PAVE)
			box(-9, -13, 8, -7, 27, STONE)
			merlons(27, STONE)
			for v in range(-13, -9):
				for u in range(-9, 9):
					if hat(u, v) > v + 40:
						setp(u, v, 27, STONE)   # merlons that would poke out of the top of the cell
		_gate_axis = axis; _gate_open = open

	var _gate_axis := -1
	var _gate_open := false

	## Tower: a sunken plank deck (44) inside a crenellated stone parapet (46, merlons 50). Damaged = the SE
	## corner knocked off, a west merlon gone, cracks down the face and a rubble heap at the foot.
	func tower(mask: int, st: int) -> void:
		stage = st; _kind = "tower"
		plan(mask, 6, 24, STONE)
		merlons(24, STONE)
		box(-11, -11, 10, 10, 46, STONE)
		box(-9, -9, 8, 8, 44, FLOOR)
		merlons(46, STONE)
		if st == 1:
			var drop := [36, 36, 39, 39, 42, 43]
			for v in range(5, 11):
				for u in range(5, 11):
					var d := (10 - u) + (10 - v)
					if d <= 5:
						setp(u, v, drop[d], STONE)
			for v in range(0, 4):
				for u in range(-11, -9):
					if hat(u, v) > 46:
						setp(u, v, 46, STONE)
			_heap(8, 11, true, 0)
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
		if m == FLOOR and top:
			# deck boards run E-W, 3 rows each (lit row, mid row, dark seam) with butt joints staggered per board;
			# the parapet (and the flag pole) throw a 2-px shadow onto the deck's north and west edges.
			if hat(u, v - 1) > H or hat(u - 1, v) > H: return P.PLANK[0]
			if hat(u, v - 2) > H or hat(u - 2, v) > H: return P.PLANK[1]
			var bv := posmod(v, 3)
			if bv == 2 or posmod(u + ((v - bv) / 3) * 5, 9) == 0: return P.PLANK[1]
			return P.PLANK[3] if bv == 0 else P.PLANK[2]
		if m == PAVE:
			var row := posmod(v, 3)
			var off := 2 if posmod((v - row) / 3, 2) == 1 else 0
			if row == 2 or posmod(u + off, 4) == 3: return P.GRAVEL[1]
			return P.GRAVEL[3] if row == 0 else P.GRAVEL[2]
		if m == DOOR:
			if top: return P.PLANK[1]
			if h == 0: return P.PLANK[0]
			if h == 4 or h == 13: return P.METAL[3] if posmod(u, 3) == 1 else P.METAL[1]
			return P.PLANK[1] if posmod(u, 3) == 0 else P.PLANK[2]
		if m == LOG:
			if top: return P.WOOD[3] if hat(u, v - 1) != H or hat(u - 1, v) != H else P.WOOD[2]
			return P.WOOD[0] if h == 0 else P.WOOD[1]
		if m == RUBBLE:
			if top:
				if hat(u, v - 1) < H or hat(u - 1, v) < H: return P.STONE[4]
				return P.STONE[2] if hat(u + 1, v) < H else P.STONE[3]
			return P.STONE[0] if h == 0 else P.STONE[1]
		if m == STONE or m == MERLON or m == FLOOR:
			if top:
				if hat(u, v - 1) < H or hat(u - 1, v) < H: return P.STONE[4]
				if hat(u, v + 1) < H or hat(u + 1, v) < H: return P.STONE[2]
				return P.STONE[4] if r % 13 == 0 else (P.STONE[2] if r % 17 == 0 else P.STONE[3])
			if h == 0: return P.STONE[0]
			var course := h / 4
			if h % 4 == 3 or posmod(u + (course % 2) * 4, 8) == 0: return P.STONE[1]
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
		if m == PLANK:
			if top: return P.PLANK[3] if posmod(u, 4) != 0 else P.PLANK[1]
			return P.PLANK[1] if posmod(u, 3) == 0 else P.PLANK[2]
		if m == POLE:
			return P.WOOD[3] if top else P.WOOD[1]
		return P.STONE[2]

	func decals() -> void:
		if _gate_axis == 0:
			_banner(-12, 6, 27, 6)
			_banner(8, 6, 27, 6)
		elif _gate_axis == 1:
			_door(-7, -4, 3, 15, _gate_open)
			_banner(-8, -7, 25, 6)
			_banner(4, -7, 25, 6)
		elif _kind == "tower":
			if stage == 1:
				_crack(9, 10, 35, 19, 1)
				_crack(-6, 10, 16, 3, 2)
			for u in range(-3, 3):
				for h in range(0, 12):
					if h < 10 or absi(u * 2 + 1) < 5:
						dec(u, 10, h, P.INK_SOFT if (u == -3 or u == 2) else (P.PLANK[2] if posmod(u, 2) == 0 else P.PLANK[1]))
			for h in range(28, 34):
				dec(0, 10, h, P.INK); dec(-1, 10, h, P.INK)
			_banner(-9, 10, 38, 12)
			_banner(5, 10, 38, 12)
			_pennant()
		elif _kind == "stone" and stage == 1:
			if _ew(_mask):
				for k in 2:
					_crack(_notch[k], 5, 15, 5, k + _mask)
			else:
				_crack_top(-1, _mask)

	## Arched door on face row vf, columns u0..u1, arch crown at height htop, in a dark stone frame.
	## Closed = vertical planks with two iron bands; open = a dark passage (lighter floor line) with the two leaves
	## folded back against the jambs.
	func _door(vf: int, u0: int, u1: int, htop: int, open: bool) -> void:
		for u in range(u0, u1 + 1):
			var e := mini(u - u0, u1 - u)
			var top := htop - maxi(0, 2 - e)
			for h in range(0, top + 1):
				var c: Color
				if e == 0 or h == top:
					c = P.STONE[1]
				elif open:
					if e <= 2: c = P.PLANK[2] if e == 1 else P.PLANK[1]
					else: c = P.INK_SOFT if h <= 1 else P.INK
				else:
					c = P.PLANK[1] if posmod(u - u0, 3) == 0 else P.PLANK[2]
					if h == 3 or h == htop - 5: c = P.METAL[3] if posmod(u - u0, 3) == 2 else P.METAL[1]
					if h == 0: c = P.PLANK[0]
				dec(u, vf, h, c)

	## Zig-zag crack on face row vf from (u0, h0) down to h1: ink with a lit stone edge on its right, stepping
	## one column every 2-3 rows (alternating sides) so it reads as one clean break, not noise.
	func _crack(u0: int, vf: int, h0: int, h1: int, salt: int) -> void:
		var u := u0
		var dir := 1
		var run := 0
		for h in range(h0, h1 - 1, -1):
			dec(u, vf, h, P.INK)
			dec(u + 1, vf, h, P.STONE[3])
			run += 1
			if run >= 2 + Px.hash3(h, salt, 71) % 2:
				run = 0
				u += dir
				dir = -dir
				dec(u, vf, h, P.INK)

	## The same break running E-W across the top of an N-S run (the only face such a run shows).
	func _crack_top(v0: int, salt: int) -> void:
		var v := v0
		var dir := 1
		var run := 0
		for u in range(-5, 5):
			dec(u, v, hat(u, v), P.INK)
			run += 1
			if run >= 2 + Px.hash3(u, salt, 73) % 2:
				run = 0
				v += dir
				dir = -dir
				dec(u, v, hat(u, v), P.INK)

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
