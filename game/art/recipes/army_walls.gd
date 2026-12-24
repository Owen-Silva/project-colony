extends RefCounted
## Army walls, gates and towers (lane army-walls). Code-drawn, Tiny Swords-inspired: a heightmap extruder over a
## padded ground grid (u,v in [-32,31] around the tile centre), drawn north to south in the 3/4 projection
## (screen y = v + origin.y - h), with an owner buffer (world v per pixel) for depth-edge ink, a 1 px INK outline,
## then a crop to the cell. Each cell draws only its own tile's points (the north pad is cleared after the ink,
## the south pad is never drawn), so painter's order (rows north to south) composes seamless runs and correct
## occlusion even between different kinds. Team parts use only the exact KEY ramp.
## v0.2.1 (lane v021-art-L15): concrete_wall (wall(), same masks + stages as stone_wall: pale grey blocks, darker
## seams, a KEY team band; damage = notches with rebar) and the modern defences via defence(kind, stage): bunker,
## mg_nest, at_gun, landmine. Same WALL_SIZE / WALL_ORIGIN cell (one tile, origin = tile centre on the ground);
## stage 0 intact, 1 damaged (landmine 1 = spent: a scorched crater). Guns are drawn in screen space over the
## heightmap (layers with an owner row, so the depth-edge ink still outlines them); they face south-west.
## v0.2.3 (lane v023-art-civ): the modern kinds redrawn "clean and bright" (Owen) to match the v0.2.3 industry
## buildings: white-capped precast concrete, an angular pillbox instead of the dome, concrete segments instead of
## sandbags, pale steel guns, a hazard kerb. Stone, palisade, gates and towers are unchanged pixel for pixel.

const WALL_SIZE := Vector2i(32, 56)
const WALL_ORIGIN := Vector2i(16, 40)   # tile centre on the ground; the 32x32 ground footprint is rows 24..55
const TOWER_SIZE := Vector2i(32, 80)
const TOWER_ORIGIN := Vector2i(16, 64)
const KINDS := ["stone_wall", "palisade", "concrete_wall"]   # army_art.gd bakes its own WALL_KINDS list, not this
const DEFENCE_KINDS := ["bunker", "mg_nest", "at_gun", "landmine"]
const NAVY_DEFENCE_KINDS := ["aa_gun", "coastal_gun", "radar_post"]   # navy-n4: Walls ids 10-12, through defence()
const KEY := [Color(1, 0, 200.25 / 255.0), Color(1, 0, 210.25 / 255.0), Color(1, 0, 220.25 / 255.0), Color(1, 0, 230.25 / 255.0)]  # team-colour key ramp, dark to light

## mask bits N=1 E=2 S=4 W=8 = connected neighbour; stage 0 intact, 1 damaged.
static func wall(kind: String, mask: int, stage: int) -> Image:
	var b := _B.new(WALL_SIZE.y, WALL_ORIGIN.y)
	if kind == "palisade":
		b.palisade(mask, stage)
	elif kind == "concrete_wall":
		b.concrete(mask, stage)
	else:
		b.stone(mask, 6, 24, stage, 0)
	return b.finish()

## One-tile modern defence (DEFENCE_KINDS), WALL_SIZE canvas at WALL_ORIGIN; stage 0 intact, 1 damaged / spent.
static func defence(kind: String, stage: int) -> Image:
	var b := _B.new(WALL_SIZE.y, WALL_ORIGIN.y)
	match kind:
		"bunker": b.bunker(stage)
		"mg_nest": b.mg_nest(stage)
		"at_gun": b.at_gun(stage)
		"aa_gun": b.aa_gun(stage)
		"coastal_gun": b.coastal_gun(stage)
		"radar_post": b.radar_post(stage)
		"sky_launcher": b.sky_launcher(stage)   # orbit-6: Walls.SKY_LAUNCHER (id 13), army_view's mod atlas cells 48/49
		"spike_trap": b.spike_trap(stage)   # v023-outart: not in DEFENCE_KINDS (pinned); army_view's mod atlas cells 40/41
		_: b.landmine(stage)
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
	enum { STONE = 1, MERLON, STAKE, PLANK, METAL, RUBBLE, POLE, FLOOR, LOG, DOOR, PAVE, CONC, CRUB, REBAR, DOME, BAG, EARTH, MINE, SCORCH, SLAB, STEEL, PILL, RING }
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
	func bites(mask: int, hw: int, h: int, salt: int, m: int = STONE, rub: int = RUBBLE) -> void:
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
					setp(uu, vv, mini(hh, h - dep), m)
		for k in 2:
			_heap(_notch[k], hw, ew, k, rub)

	## A rubble heap against the wall foot: four fallen blocks (a 3x2 block 3 high on the wall, a 3x1 block 2 high,
	## a 2x2 slab and a pebble out front), mirrored for k 1. South of the face at v = hw for an E-W run, west (k 0)
	## or east (k 1) of the side for an N-S run. Each block stands on the ground, so it reads grounded.
	const _HEAP := [[-3, -1, 0, 1, 3], [1, 3, 0, 0, 2], [0, 1, 1, 2, 1], [3, 3, 2, 2, 1]]

	func _heap(c: int, hw: int, ew: bool, k: int, m: int = RUBBLE) -> void:
		for b in _HEAP:
			for dd in range(b[0], b[1] + 1):
				var d: int = dd if k == 0 else -dd
				for r in range(b[2], b[3] + 1):
					var uu: int = c + d if ew else (-hw - 1 - r if k == 0 else hw + r)
					var vv: int = hw + r if ew else c + d
					if hat(uu, vv) < 0 and absi(vv) <= 15 and absi(uu) <= 15:
						setp(uu, vv, b[4], m)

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
		if m >= CONC:
			return _shade_modern(m, u, v, h, top, H, r)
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
		elif _kind in ["concrete", "bunker", "mg_nest", "at_gun", "landmine", "aa_gun", "coastal_gun", "radar_post", "sky_launcher"]:
			_decals_modern()
		elif _kind == "spike_trap":
			_decals_spike()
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
	func _crack(u0: int, vf: int, h0: int, h1: int, salt: int, edge: Color = P.STONE[3]) -> void:
		var u := u0
		var dir := 1
		var run := 0
		for h in range(h0, h1 - 1, -1):
			dec(u, vf, h, P.INK)
			dec(u + 1, vf, h, edge)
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

	# --- modern defences: v0.2.1 shapes (lane v021-art-L15), v0.2.3 "clean and bright" look (lane v023-art-civ) ---
	# Same light warm concrete as the v0.2.3 industry buildings: tops lit near-white (WOOL), faces warm light grey
	# (GRAVEL[3]) under a white arris, crisp lit-left / shaded-right edges, pale steel, a yellow hazard kerb and the
	# KEY team band. Each kind reads at 1x by outline: a long flat-topped run (wall), an angular pillbox with a cupola
	# and an antenna (bunker), an open ring round a gun on a tripod (MG nest), a raised pad with a wheeled gun behind
	# a shield (AT gun), a small disc in turned earth (landmine).

	## Concrete wall: the stone_wall masks and stages on a lower (20), thinner (10) flat-topped run with no merlons:
	## precast panels (joints every 8) under a white cap, a KEY team band; damage = the same two notches, rust rebar.
	func concrete(mask: int, st: int) -> void:
		stage = st; _mask = mask; _kind = "concrete"
		plan(mask, 5, 20, CONC)
		if st == 1:
			bites(mask, 5, 20, 7 * 16 + mask, CONC, CRUB)
			var ew := _ew(mask)
			for k in 2:
				for j in 2:
					var t: int = _notch[k] - 1 + j * 2
					var w := -2 + j * 3
					setp(t if ew else w, w if ew else t, 16 - j, REBAR)

	## Bunker: an angular concrete pillbox, an octagon (28 x 22, corners cut) with 11-high walls under a parapet rim
	## round a flat roof; a raised observation cupola at the back left, a steel roof hatch, a steel antenna with a KEY
	## pennant, and a dark firing slit under the KEY band on the south face. Stage 1: the south-east corner blown in
	## (pale rubble, rust rebar), the antenna snapped.
	func bunker(st: int) -> void:
		stage = st; _kind = "bunker"
		for v in range(-11, 11):
			for u in range(-14, 14):
				var fu := absf(u + 0.5)
				var fv := absf(v + 0.5)
				if fu > 14.0 or fv > 11.0 or fu + fv > 19.5:
					continue
				var inner := fu <= 12.0 and fv <= 9.0 and fu + fv <= 17.0
				setp(u, v, 11 if inner else 12, PILL)
		box(-8, -8, -2, -3, 16, PILL)
		box(4, -6, 6, -4, 12, STEEL)
		setp(9, -6, 20 if st == 0 else 14, STEEL)
		if st == 1:
			for v in range(-4, 11):
				for u in range(1, 14):
					var hh := hat(u, v)
					var d := Vector2(u - 8, v - 5).length()
					if hh >= 0 and d < 6.5 + float(Px.hash3(u, v, 5) % 2):
						setp(u, v, maxi(3, hh - 8 + int(d * 0.7)), CRUB)
			setp(7, 4, hat(7, 4) + 4, REBAR)
			setp(10, 6, hat(10, 6) + 3, REBAR)
			for v in range(11, 14):
				for u in range(3, 12):
					if hat(u, v) < 0 and Px.hash3(u, v, 17) % 4 != 0:
						setp(u, v, 1 + Px.hash3(u, v, 19) % 3, CRUB)

	## MG nest: a ring of precast concrete segments (outer 13, inner 9, 6 high, KEY band on the front arc) open at
	## the back, a pale paved floor, an MG with a small shield on a tripod aiming south-west and a KEY pennant on a
	## steel pole at the back right. Stage 1: the front segments blown down to rubble and the gun knocked over.
	func mg_nest(st: int) -> void:
		stage = st; _kind = "mg_nest"
		for v in range(-13, 13):
			for u in range(-14, 14):
				var fu := u + 0.5
				var fv := (v + 0.5) / 0.85
				var rr := sqrt(fu * fu + fv * fv)
				if rr > 13.0:
					continue
				if rr < 9.0 or (v < -7 and absi(u * 2 + 1) <= 5):
					setp(u, v, 0, SLAB)
				elif st == 1 and v > 0 and u > -3 and u < 8:
					setp(u, v, 2 + Px.hash3(u, v, 23) % 2, CRUB)
				else:
					setp(u, v, 6, RING)
		setp(9, -8, 15, STEEL)

	## AT gun: a raised concrete pad (1 high, yellow hazard kerb) behind a low concrete crescent, the gun itself in
	## screen space (split trail behind, two rubber-tyred wheels, a slanted pale-steel shield with a KEY stripe, a long
	## barrel with a muzzle brake aiming south-west). Stage 1: shield corner torn off, barrel drooped to the ground,
	## the crescent breached.
	func at_gun(st: int) -> void:
		stage = st; _kind = "at_gun"
		for v in range(-12, 13):
			for u in range(-13, 13):
				var fu := u + 0.5
				var fv := (v + 0.5) / 0.85
				var rr := sqrt(fu * fu + fv * fv)
				if rr > 12.5:
					continue
				if rr >= 9.5 and v >= 1:
					if st == 0 or u < -1 or u > 4:
						setp(u, v, 4, RING)
					else:
						setp(u, v, 1 + Px.hash3(u, v, 29) % 2, CRUB)
				elif rr < 10.5:
					setp(u, v, 1, SLAB)

	## Landmine: a small steel disc (7 across) half buried in a neat patch of turned earth, a 2x2 pressure plate with
	## a KEY dot; clods cover part of the rim. Stage 1 (spent): a scorched crater with a thrown-up earth rim.
	func landmine(st: int) -> void:
		stage = st; _kind = "landmine"
		for v in range(-9, 9):
			for u in range(-10, 10):
				var fu := u + 0.5
				var fv := (v + 0.5) / 0.8
				var rm := sqrt(fu * fu + fv * fv)
				var rr := rm + float(Px.hash3(u, v, 9) % 3) * 0.4
				if st == 0:
					if rm < 3.6:
						setp(u, v, 2 if rm < 1.6 else 1, MINE)
					elif rr < 6.5:
						setp(u, v, 0, EARTH)
				else:
					if rr < 4.0:
						setp(u, v, 0, SCORCH)
					elif rr < 6.2:
						setp(u, v, 1, EARTH)
					elif rr < 8.5 and Px.hash3(u, v, 13) % 3 == 0:
						setp(u, v, 0, SCORCH)
		if st == 0:
			for p in [[-3, 1], [-2, 2], [-1, 2], [2, 2], [3, 1], [-4, 0], [3, -2]]:
				setp(p[0], p[1], 2, EARTH)
			setp(1, -2, 3, MINE)

	## Spike trap (v023-outart): a shallow pit of dark turned earth in a low plank frame, a staggered bed of sharpened
	## stakes with pale cut tips, dug spoil outside the frame and a marker stake with a team KEY rag at the back-right
	## corner. Stage 1 (sprung): the stakes snapped to stumps, two lying across the pit, the front board kicked loose.
	func spike_trap(st: int) -> void:
		stage = st; _kind = "spike_trap"
		for v in range(-7, 7):
			for u in range(-9, 9):
				if u == -9 or u == 8 or v == -7 or v == 6:
					if st == 1 and v == 6 and u >= -3 and u <= 2:
						setp(u, v, 0, EARTH)
					else:
						setp(u, v, 1, PLANK)
				else:
					setp(u, v, 0, EARTH)
		for p in [[-10, -4], [-10, -3], [-10, 2], [9, -2], [9, 3], [9, 4], [-6, 7], [-5, 7], [4, 7]]:
			setp(p[0], p[1], 1, EARTH)
		for row in [[-5, 0], [-2, 2], [1, 0], [4, 2]]:
			var v: int = row[0]
			for k in 4:
				var u: int = -6 + int(row[1]) + k * 4
				if u > 6:
					continue
				var h := 4 + Px.hash3(u, v, 51) % 2
				if st == 1:
					h = 3 if Px.hash3(u, v, 53) % 5 == 0 else 1 + Px.hash3(u, v, 52) % 2
				setp(u, v, h, POLE)
		if st == 1:
			for k in 5:
				setp(-6 + k, -1 + k / 2, 1, POLE)
				setp(2 + k, 3 - k / 3, 1, POLE)
		setp(7, -6, 10 if st == 0 else 6, POLE)

	func _decals_spike() -> void:
		for v in range(-6, 6):
			for u in range(-8, 8):
				if hat(u, v) == 0:
					dec(u, v, 0, P.DIRT[0] if (v == -6 or u == -8) else (P.DIRT[0] if Px.hash3(u, v, 57) % 6 == 0 else P.DIRT[1]))
		for v in range(-6, 6):
			for u in range(-8, 8):
				var H := hat(u, v)
				if H >= 3 and mt[u + 32 + (v + 32) * G] == POLE:
					dec(u, v, H, P.PLANK[3])
					dec(u, v, H - 1, P.WOOD[3])
		# the team rag on the marker stake (east of its top, 3 wide; sprung = a torn 2 px scrap)
		var x := 7 + 16 + PAD + 1
		var y := -6 + oy + PAD - (10 if stage == 0 else 6)
		var w := 3 if stage == 0 else 2
		for i in w:
			_put(x + i, y + 1 + i / 2, -6, TK[3] if i == 0 else TK[2])
			_put(x + i, y + 2 + i / 2, -6, TK[1] if i < 2 else TK[0])
			if stage == 0:
				_put(x + i, y + 3 + i / 2, -6, TK[0])

	## The KEY band rows of a modern concrete face (-1 = none): wall 15-16, bunker 8-9, MG ring 3-4 (front arc only).
	func _band(m: int, v: int, h: int, H: int) -> int:
		if m == CONC:
			return 1 if h == 15 else (2 if h == 16 else -1)
		if m == PILL and H >= 11:
			return 1 if h == 8 else (2 if h == 9 else -1)
		if m == RING and H >= 6 and v >= 0:
			return 1 if h == 3 else (2 if h == 4 else -1)
		return -1

	func _shade_modern(m: int, u: int, v: int, h: int, top: bool, H: int, r: int) -> Color:
		if m == CONC or m == PILL or m == RING:
			if top:
				if m == PILL and H == 11:   # bunker roof membrane inside the parapet; the rim shades its N/W edge
					if hat(u, v - 1) > H or hat(u - 1, v) > H: return P.GRAVEL[2]
					return P.GRAVEL[3]
				if hat(u, v - 1) < H or hat(u - 1, v) < H: return P.WOOL[3]
				if hat(u, v + 1) < H or hat(u + 1, v) < H: return P.WOOL[1]
				if m == CONC and (posmod(u, 8) == 0 or posmod(v, 8) == 0): return P.WOOL[1]
				if m == RING and (_bag_seg(u + 1, v) != _bag_seg(u, v) or _bag_seg(u, v + 1) != _bag_seg(u, v)): return P.WOOL[1]
				return P.WOOL[2]
			if h == 0: return P.GRAVEL[1]
			var band := _band(m, v, h, H)
			if band >= 0: return TK[band]
			if h == H - 1: return P.WOOL[3]
			if h == 1: return P.GRAVEL[2]
			if hat(u - 1, v) < h: return P.WOOL[2]
			if hat(u + 1, v) < h: return P.GRAVEL[2]
			if m == CONC and (posmod(u, 8) == 0 or h == 10): return P.GRAVEL[2]
			if m == RING and _bag_seg(u + 1, v) != _bag_seg(u, v): return P.GRAVEL[2]
			if m == PILL and h == H - 2: return P.WOOL[2]
			return P.GRAVEL[3]
		if m == SLAB:
			if top:
				if hat(u, v - 1) > H or hat(u - 1, v) > H: return P.GRAVEL[2]
				if hat(u, v - 1) < H or hat(u - 1, v) < H: return P.WOOL[2]
				if posmod(u, 6) == 0 or posmod(v, 6) == 0: return P.WOOL[1]
				return P.GRAVEL[3]
			return P.BRASS[3] if posmod(u, 4) < 2 else P.INK_SOFT
		if m == STEEL:
			if top: return P.METAL[4] if (hat(u, v - 1) < H or hat(u - 1, v) < H) else P.METAL[3]
			if h == 0: return P.METAL[1]
			return P.METAL[3] if hat(u - 1, v) < h else P.METAL[2]
		if m == CRUB:
			if top:
				if hat(u, v - 1) < H or hat(u - 1, v) < H: return P.WOOL[2]
				return P.GRAVEL[2] if hat(u + 1, v) < H else P.GRAVEL[3]
			return P.GRAVEL[1] if h == 0 else P.GRAVEL[2]
		if m == REBAR:
			return P.LEATHER[3] if top else P.LEATHER[1]
		if m == EARTH:
			if top:
				if hat(u, v - 1) < H or hat(u - 1, v) < H: return P.DIRT[3]
				return P.DIRT[1] if r % 7 == 0 else P.DIRT[2]
			return P.DIRT[0] if h == 0 else P.DIRT[1]
		if m == MINE:
			if top:
				if hat(u, v - 1) < H or hat(u - 1, v) < H: return P.METAL[4] if H >= 2 else P.METAL[3]
				return P.METAL[2]
			return P.METAL[1]
		if m == SCORCH:
			return P.INK_SOFT if r % 3 != 0 else P.DIRT[0]
		return P.GRAVEL[3]

	func _bag_seg(u: int, v: int) -> int:
		return int(floor((atan2((v + 0.5) / 0.85, u + 0.5) + PI) / TAU * 20.0))

	## AA gun (navy-n4): an octagonal concrete pit (ring 6 high, KEY band on the front arc, open at the back) on a
	## pale paved floor with two ready-ammo lockers, a twin-barrel AA gun on a pedestal aiming steeply up to the
	## north-east behind a small pale-steel shield with a KEY stripe. Stage 1: barrels snapped off and lying on the
	## floor, the front-right of the ring blown down to rubble.
	func aa_gun(st: int) -> void:
		stage = st; _kind = "aa_gun"
		for v in range(-13, 13):
			for u in range(-14, 14):
				var fu := absf(u + 0.5)
				var fv := absf(v + 0.5)
				if fu > 13.5 or fv > 12.5 or fu + fv > 19.0:
					continue
				if (fu <= 10.5 and fv <= 9.5 and fu + fv <= 15.0) or (v < -9 and absi(u * 2 + 1) <= 5):
					setp(u, v, 0, SLAB)
				elif st == 1 and v > 1 and u > -2 and u < 10:
					setp(u, v, 2 + Px.hash3(u, v, 31) % 2, CRUB)
				else:
					setp(u, v, 6, RING)
		box(-10, -8, -8, -6, 3, STEEL)
		box(7, -8, 9, -6, 3, STEEL)

	## Coastal gun (navy-n4): a broad round casemate (11 high, raised rim, KEY band on the face) carrying a big
	## flat-topped steel turret (with a cupola) with a long thick barrel aiming out to sea (south-west) and a KEY pennant on a mast at the
	## back right. Stage 1: a shell crater through the right of the turret and casemate, rubble spilling out in
	## front, the barrel snapped off and lying across the front.
	func coastal_gun(st: int) -> void:
		stage = st; _kind = "coastal_gun"
		for v in range(-13, 13):
			for u in range(-15, 15):
				var fu := u + 0.5
				var fv := (v + 0.5) / 0.85
				var rr := sqrt(fu * fu + fv * fv)
				if rr > 14.5:
					continue
				setp(u, v, 12 if rr > 12.5 else 11, PILL)
		for v in range(-11, 5):
			for u in range(-9, 9):
				var fu := u + 0.5
				var fv := (v + 3.5) / 0.85
				var d := sqrt(fu * fu + fv * fv)
				if d <= 7.5:
					setp(u, v, 15 if d <= 6.3 else 14, STEEL)
		box(2, -8, 4, -6, 17 if st == 0 else 15, STEEL)   # commander's cupola
		setp(11, -8, 22 if st == 0 else 14, STEEL)
		if st == 1:
			for v in range(-7, 13):
				for u in range(1, 15):
					var hh := hat(u, v)
					var d := Vector2(u - 7, v - 3).length()
					if hh >= 0 and d < 6.5 + float(Px.hash3(u, v, 37) % 2):
						setp(u, v, maxi(3, hh - 9 + int(d * 0.8)), CRUB)
			setp(5, 4, hat(5, 4) + 4, REBAR)
			setp(9, 6, hat(9, 6) + 3, REBAR)
			for v in range(12, 15):
				for u in range(2, 12):
					if hat(u, v) < 0 and Px.hash3(u, v, 41) % 4 != 0:
						setp(u, v, 1 + Px.hash3(u, v, 43) % 3, CRUB)

	## Radar post (navy-n4): a pale paved pad, a small concrete equipment hut (11 high, KEY band) with a KEY pennant
	## on its roof, and a steel lattice mast carrying a wide mesh antenna. Stage 1: the mast buckled halfway, the
	## antenna down on the pad, the hut's front corner blown in.
	func radar_post(st: int) -> void:
		stage = st; _kind = "radar_post"
		for v in range(-11, 11):
			for u in range(-13, 13):
				var fu := absf(u + 0.5)
				var fv := absf(v + 0.5)
				if fu > 12.5 or fv > 10.5 or fu + fv > 19.0:
					continue
				setp(u, v, 0, SLAB)
		box(-12, -2, -3, 7, 11, PILL)
		setp(-11, -1, 18 if st == 0 else 13, STEEL)
		for p: Vector2i in [Vector2i(3, -5), Vector2i(9, -5), Vector2i(3, -1), Vector2i(9, -1)]:
			setp(p.x, p.y, 2, STEEL)
		if st == 1:
			for v in range(2, 9):
				for u in range(-9, -2):
					var d := Vector2(u + 4, v - 7).length()
					if hat(u, v) >= 0 and d < 4.5 + float(Px.hash3(u, v, 47) % 2):
						setp(u, v, maxi(2, hat(u, v) - 9 + int(d * 1.2)), CRUB)
			setp(-5, 6, 6, REBAR)

	## Sky launcher (orbit-6): a square paved pad, two low concrete blocks at its front corners (KEY band), a steel
	## foot, and two fat white rockets with red noses side by side in a rack, leaning a little to the west. Stage 1:
	## one rocket gone and one broken off, its nose on the pad, the right block blown to rubble.
	func sky_launcher(st: int) -> void:
		stage = st; _kind = "sky_launcher"
		for v in range(-11, 13):
			for u in range(-14, 14):
				if absf(u + 0.5) + absf(v) < 23.0:
					setp(u, v, 0, SLAB)
		box(-14, 5, -6, 11, 6, RING)
		if st == 0:
			box(5, 5, 13, 11, 6, RING)
		else:
			for v in range(3, 13):
				for u in range(3, 14):
					if Px.hash3(u, v, 53) % 5 != 0:
						setp(u, v, 1 + Px.hash3(u, v, 59) % 4, CRUB)
			setp(9, 8, 8, REBAR)
		box(-9, -4, 8, 3, 4, STEEL)

	## Southmost column of u that is not rubble (the face the viewer sees), or NONE.
	func _front(u: int) -> int:
		for v in range(15, -17, -1):
			var i := u + 32 + (v + 32) * G
			if hm[i] >= 0 and mt[i] != CRUB:
				return v
		return NONE

	## KEY pennant flying east from the top of a pole at (u, v), height h (owner row v).
	func _flag(u: int, v: int, h: int, n: int) -> void:
		var x := u + 1 + 16 + PAD
		var y := v + oy + PAD - h
		for i in n:
			var hgt := 4 - (i * 3) / n
			for j in hgt:
				var c: Color = TK[3] if j == 0 else (TK[2] if j < hgt - 1 else TK[0])
				if stage == 1 and (i + j) % 3 == 0 and i > 1: continue
				_put(x + i, y + j + i / 3, v, c)

	func _decals_modern() -> void:
		var x := 16 + PAD
		var y := oy + PAD
		if _kind == "concrete":
			if stage == 1:
				if _ew(_mask):
					for k in 2:
						_crack(_notch[k], 4, 11, 3, k + _mask, P.WOOL[2])
				else:
					_crack_top(-1, _mask)
		elif _kind == "bunker":
			for u in range(-7, 7):
				var vf := _front(u)
				if vf == NONE or hat(u, vf) < 11: continue
				dec(u, vf, 7, P.WOOL[3])
				dec(u, vf, 6, P.INK)
				dec(u, vf, 5, P.INK)
				dec(u, vf, 4, P.GRAVEL[2])
			for u in [-4, 3]:   # the gun muzzles glinting in the slit
				var vf := _front(u)
				if vf != NONE and hat(u, vf) >= 11:
					dec(u, vf, 5, P.METAL[2])
			for u in range(-7, -2):   # cupola vision slit
				dec(u, -3, 13, P.INK)
			if stage == 0:
				_flag(9, -6, 20, 6)
			else:
				_crack(-6, _front(-6), 11, 1, 5, P.WOOL[2])
		elif _kind == "mg_nest":
			_mg(x, y)
			_flag(9, -8, 15, 6 if stage == 0 else 4)
		elif _kind == "at_gun":
			_atg(x, y)
		elif _kind == "aa_gun":
			_aa(x, y)
		elif _kind == "coastal_gun":
			_cg(x, y)
		elif _kind == "radar_post":
			_radar(x, y)
		elif _kind == "sky_launcher":
			_sky(x, y)
		elif _kind == "landmine" and stage == 0:
			dec(-1, 0, 2, TK[2])
			dec(0, 0, 2, TK[3])

	## MG on a tripod at the nest centre (ground point x, y), barrel to the lower left behind a small pale shield with
	## a KEY stripe; owner row 3 so the front segments hide its feet. Stage 1: knocked over on the floor.
	func _mg(x: int, y: int) -> void:
		var vo := 3
		if stage == 1:
			_sline(x - 5, y - 1, x + 3, y - 4, vo, P.METAL[2])
			_sline(x - 4, y - 2, x + 2, y - 5, vo, P.METAL[3])
			_sline(x + 3, y - 4, x + 6, y - 2, vo, P.METAL[1])
			_sline(x + 1, y - 1, x + 4, y - 3, vo, P.METAL[1])
			_sp(x - 6, y - 3, vo, P.METAL[3])
			_sp(x - 6, y - 2, vo, TK[2])
			_sp(x - 7, y - 2, vo, TK[1])
			return
		_sline(x, y - 8, x - 4, y - 2, vo, P.METAL[1])
		_sline(x, y - 8, x + 4, y - 2, vo, P.METAL[1])
		_sline(x + 1, y - 8, x + 2, y - 4, vo, P.METAL[0])
		_sline(x + 2, y - 10, x + 5, y - 12, vo, P.METAL[1])
		_sp(x + 5, y - 11, vo, P.METAL[0])
		for i in range(-2, 2):
			_sp(x + i, y - 10, vo, P.METAL[4])
			_sp(x + i, y - 9, vo, P.METAL[3])
			_sp(x + i, y - 8, vo, P.METAL[1])
		_sp(x + 2, y - 9, vo, P.METAL[2])
		_sp(x + 2, y - 8, vo, P.METAL[1])
		_sp(x - 1, y - 7, vo, P.BRASS[3])
		_sp(x - 2, y - 6, vo, P.BRASS[2])
		_sp(x - 2, y - 5, vo, P.BRASS[3])
		for j in 7:   # shield plate
			for i in 3:
				var c: Color = P.METAL[3]
				if i == 0: c = P.METAL[4]
				elif i == 2: c = P.METAL[2]
				if j == 2: c = TK[2]
				elif j == 3: c = TK[1]
				elif j == 6: c = P.METAL[1]
				_sp(x - 6 + i, y - 14 + j + i / 2, vo, c)
		_sline(x - 3, y - 10, x - 8, y - 8, vo, P.METAL[3])
		_sline(x - 3, y - 9, x - 8, y - 7, vo, P.METAL[1])
		_sp(x - 6, y - 8, vo, P.INK_SOFT)
		_sline(x - 9, y - 7, x - 13, y - 5, vo, P.METAL[2])
		_sp(x - 14, y - 5, vo, P.METAL[4])
		_sp(x - 14, y - 4, vo, P.METAL[2])

	## Anti-tank gun in screen space at ground point (x, y): trail (row -4), far wheel (-3), shield (0), barrel (2),
	## near wheel (4), so each part inks against the one behind it.
	func _atg(x: int, y: int) -> void:
		_sline(x + 1, y - 6, x + 12, y - 13, -4, P.METAL[2])
		_sline(x + 3, y - 5, x + 14, y - 10, -4, P.METAL[2])
		_sp(x + 13, y - 13, -4, P.METAL[1])
		_sp(x + 15, y - 10, -4, P.METAL[1])
		_disc(x - 4, y - 6, 3, -3)
		for i in 14:
			var top := y - 17 + (i * 6) / 13
			var hgt := 8
			if stage == 1 and i > 8:
				hgt -= (i - 8) * 2
			for j in maxi(hgt, 0):
				var c: Color = P.METAL[3]
				if j == 0: c = P.METAL[4]
				elif j == 3: c = TK[2]
				elif j == 4: c = TK[1]
				elif j == hgt - 1: c = P.METAL[1]
				elif i == 0: c = P.METAL[4]
				elif i == 13: c = P.METAL[2]
				if stage == 1 and (i == 4 and j == 2 or i == 6 and j == 5): c = P.INK
				_sp(x - 7 + i, top + j, 0, c)
		if stage == 0:
			_sline(x - 1, y - 13, x - 6, y - 10, 2, P.METAL[4])
			_sline(x - 1, y - 12, x - 6, y - 9, 2, P.METAL[2])
			_sline(x - 7, y - 10, x - 15, y - 6, 2, P.METAL[3])
			_sp(x - 16, y - 7, 2, P.METAL[4])
			_sp(x - 16, y - 6, 2, P.METAL[3])
			_sp(x - 16, y - 5, 2, P.METAL[1])
		else:
			_sline(x - 1, y - 12, x - 5, y - 8, 2, P.METAL[2])
			_sline(x - 5, y - 8, x - 11, y - 2, 2, P.METAL[2])
			_sp(x - 12, y - 2, 2, P.METAL[3])
		_disc(x + 5, y - 4, 3, 4)

	## Twin AA gun at the pit centre (ground point x, y), owner row 3 so the front ring hides the pedestal foot.
	func _aa(x: int, y: int) -> void:
		var vo := 3
		for j in range(1, 6):
			_sp(x - 1, y - j, vo, P.METAL[3]); _sp(x, y - j, vo, P.METAL[2]); _sp(x + 1, y - j, vo, P.METAL[1])
		for i in range(-4, 5):
			_sp(x + i, y - 6, vo, P.METAL[4] if i < 1 else P.METAL[3])
			_sp(x + i, y - 5, vo, P.METAL[1])
		if stage == 0:
			_sline(x - 1, y - 11, x + 5, y - 27, vo, P.METAL[4])
			_sline(x, y - 11, x + 6, y - 27, vo, P.METAL[2])
			_sline(x + 2, y - 10, x + 8, y - 26, vo, P.METAL[3])
			_sline(x + 3, y - 10, x + 9, y - 26, vo, P.METAL[1])
			for t: Vector2i in [Vector2i(5, -28), Vector2i(6, -28), Vector2i(8, -27), Vector2i(9, -27)]:
				_sp(x + t.x, y + t.y, vo, P.INK_SOFT)
			_sp(x + 3, y - 19, vo, P.METAL[4]); _sp(x + 4, y - 19, vo, P.METAL[4])   # sight bar
			_sp(x + 1, y - 15, vo, P.BRASS[3]); _sp(x + 2, y - 15, vo, P.BRASS[2]); _sp(x + 1, y - 14, vo, P.BRASS[2])
		else:
			_sline(x - 1, y - 11, x + 1, y - 16, vo, P.METAL[3])
			_sline(x + 2, y - 10, x + 4, y - 15, vo, P.METAL[2])
			_sp(x + 1, y - 17, vo, P.INK_SOFT); _sp(x + 4, y - 16, vo, P.INK_SOFT)
			_sline(x + 4, y - 3, x + 11, y - 6, vo, P.METAL[3])
			_sline(x + 4, y - 2, x + 11, y - 5, vo, P.METAL[1])
			_sline(x - 9, y - 4, x - 4, y - 1, vo, P.METAL[2])
		for i in range(-2, 4):   # breech cradle
			for j in range(7, 12):
				var c: Color = P.METAL[3]
				if i == -2: c = P.METAL[4]
				elif i == 3: c = P.METAL[1]
				elif j == 7: c = P.METAL[1]
				_sp(x + i, y - j, vo, c)
		for i in 11:   # shield plate, slanted, KEY stripe
			var top := y - 13 + i / 4
			for j in 6:
				var c: Color = P.METAL[3]
				if j == 0: c = P.METAL[4]
				elif j == 2: c = TK[2]
				elif j == 3: c = TK[1]
				elif j == 5: c = P.METAL[1]
				elif i == 0: c = P.METAL[4]
				if stage == 1 and (i == 3 and j == 1 or i == 7 and j == 4 or i == 8 and j == 4): c = P.INK
				if stage == 1 and i >= 9 and j < 3: continue
				_sp(x - 7 + i, top + j, vo + 1, c)

	## Coastal gun barrel and mantlet (screen space, ground point x, y); owner row 13 so it lies over the casemate face.
	func _cg(x: int, y: int) -> void:
		var vo := 13
		for i in range(-7, -2):
			for j in range(11, 16):
				var c: Color = P.METAL[2]
				if j == 15: c = P.METAL[4]
				elif i == -7: c = P.METAL[3]
				elif j == 11: c = P.METAL[1]
				_sp(x + i, y - j, vo, c)
		if stage == 0:
			_sline(x - 7, y - 15, x - 15, y - 11, vo, P.METAL[4])
			_sline(x - 7, y - 14, x - 15, y - 10, vo, P.METAL[3])
			_sline(x - 7, y - 13, x - 15, y - 9, vo, P.METAL[2])
			_sline(x - 7, y - 12, x - 15, y - 8, vo, P.METAL[1])
			for j in range(-13, -6):
				_sp(x - 16, y + j, vo, P.METAL[4] if j == -13 else (P.METAL[1] if j == -7 else P.METAL[3]))
			_sp(x - 17, y - 10, vo, P.INK_SOFT); _sp(x - 17, y - 9, vo, P.INK_SOFT)
			_flag(11, -8, 22, 6)
		else:
			_sline(x - 7, y - 14, x - 10, y - 12, vo, P.METAL[3])
			_sline(x - 7, y - 12, x - 10, y - 11, vo, P.METAL[1])
			_sp(x - 11, y - 12, vo, P.INK_SOFT)
			_sline(x - 14, y - 2, x - 4, y + 1, vo, P.METAL[4])
			_sline(x - 14, y - 1, x - 4, y + 2, vo, P.METAL[2])
			_sline(x - 14, y, x - 4, y + 3, vo, P.METAL[1])

	## Radar lattice mast (feet at u 3..9, v -5..-1) with a wide mesh antenna on top; stage 1 buckled, antenna down.
	func _radar(x: int, y: int) -> void:
		var vo := -1
		var top := 29 if stage == 0 else 15
		for k in range(0, top, 1):
			var lx := x + 3 + (k * 3) / 29
			var rx := x + 9 - (k * 3) / 29
			_sp(lx, y - 3 - k, vo, P.METAL[3])
			_sp(rx, y - 3 - k, vo, P.METAL[1])
		for k in range(0, top - 4, 5):
			var lx0 := x + 3 + (k * 3) / 29
			var rx1 := x + 9 - ((k + 5) * 3) / 29
			var lx1 := x + 3 + ((k + 5) * 3) / 29
			_sline(lx0, y - 3 - k, rx1, y - 8 - k, vo, P.METAL[2])
			_sline(x + 9 - (k * 3) / 29, y - 3 - k, lx1, y - 8 - k, vo, P.METAL[1])
		if stage == 0:
			for i in range(5, 8):
				_sp(x + i, y - 32, vo, P.METAL[3])
			for i in 19:
				var bow := ((i - 9) * (i - 9)) / 27
				for j in 5:
					var c: Color = P.METAL[3] if (i + j) % 2 == 0 else P.METAL[1]
					if j == 0: c = P.METAL[4]
					elif j == 4: c = P.METAL[1]
					elif i == 0 or i == 18: c = P.METAL[2]
					_sp(x - 3 + i, y - 37 + j - bow, vo, c)
			_sp(x + 6, y - 38, vo, TK[3]); _sp(x + 6, y - 39, vo, TK[2])
		else:
			_sline(x + 4, y - 18, x + 13, y - 13, vo, P.METAL[3])
			_sline(x + 8, y - 18, x + 14, y - 15, vo, P.METAL[1])
			for i in 15:
				for j in 3:
					var c: Color = P.METAL[3] if (i + j) % 2 == 0 else P.METAL[1]
					if j == 0: c = P.METAL[4]
					if i == 4 and j == 1: c = P.INK
					_sp(x + 1 + i, y + 3 + j + i / 6, 9, c)
		_flag(-11, -1, 18 if stage == 0 else 13, 6)

	## The two rockets and the rack of the sky launcher (screen space, ground point x, y), owner row 4 so they stand
	## in front of the steel foot.
	func _sky(x: int, y: int) -> void:
		var vo := 4
		for n in 2:
			var tall := 27
			if stage == 1:
				tall = 13 if n == 0 else 4
			for j in tall:
				var l := x - 7 + n * 9 - j / 6
				var a := 0          # columns a..b of the 6 px body
				var b := 5
				if j >= 26: a = 2; b = 3
				elif j >= 24: a = 1; b = 4
				if j < 6:           # fins at the foot
					a = -1 if j > 1 else -2
					b = 6 if j > 1 else 7
					if n == 0: b = mini(b, 6)
					else: a = maxi(a, -1)
				for i in range(a, b + 1):
					if stage == 1 and j >= tall - 3 and Px.hash3(i, j, 61 + n) % 3 != 0:
						continue
					var c: Color = [P.CERAMIC[4], P.CERAMIC[4], P.CERAMIC[3], P.CERAMIC[3], P.CERAMIC[2], P.CERAMIC[1]][clampi(i, 0, 5)]
					if i < 0 or i > 5: c = P.ROOF[3] if i < 0 else P.ROOF[1]
					elif j < 2: c = P.METAL[2] if i < 3 else P.METAL[1]
					elif j >= 20: c = P.ROOF[3] if i < 2 else (P.ROOF[2] if i < 4 else P.ROOF[1])
					elif j == 19: c = P.INK_SOFT
					elif j == 14 or j == 15: c = TK[3] if i < 2 else (TK[2] if i < 4 else TK[1])
					if stage == 1 and j >= tall - 4 and c != P.INK_SOFT: c = P.INK_SOFT if i % 2 == 0 else c
					_sp(l + i, y - 5 - j, vo, c)
		if stage == 0:
			for j in range(0, 22):       # the post between them
				var l := x - j / 6
				_sp(l, y - 5 - j, vo - 3, P.METAL[2]); _sp(l + 1, y - 5 - j, vo - 3, P.METAL[1])
			for j: int in [8, 17]:       # two clamps hold both
				for i in range(-8, 10):
					_sp(x - j / 6 + i, y - 5 - j, vo + 1, P.METAL[4] if i < 0 else P.METAL[3])
					_sp(x - j / 6 + i, y - 4 - j, vo + 1, P.METAL[1])
		else:
			for i in range(-8, 3):
				_sp(x - 1 + i, y - 13, vo + 1, P.METAL[3])
				_sp(x - 1 + i, y - 12, vo + 1, P.METAL[1])
			for j in 5:                  # the nose of the broken one lies on the pad
				for i in range(0, 8 - absi(j - 2) * 2):
					_sp(x - 5 + i, y + 5 + j, 12, P.CERAMIC[3] if i < 2 else (P.ROOF[3] if j < 2 else (P.ROOF[2] if j < 4 else P.ROOF[1])))

	## Rubber-tyred wheel: dark tyre ring round a pale steel hub.
	func _disc(cx: int, cy: int, r: int, vo: int) -> void:
		for dy in range(-r, r + 1):
			for dx in range(-r, r + 1):
				var d2 := dx * dx + dy * dy
				if d2 <= r * r + 1:
					var c: Color = P.METAL[4] if d2 == 0 else (P.METAL[3] if d2 <= 2 else (P.METAL[1] if d2 <= 4 else P.INK_SOFT))
					_sp(cx + dx, cy + dy, vo, c)

	## Screen-space pixel for parts the heightmap can't hold (guns): drawn over anything whose owner row is not
	## nearer than vo, with owner vo so the depth-edge ink still outlines it against what is behind.
	func _sp(x: int, y: int, vo: int, c: Color) -> void:
		if x < 0 or y < 0 or x >= W or y >= Hp:
			return
		var i := x + y * W
		if own[i] == NONE or own[i] <= vo:
			col[i] = c
			own[i] = vo

	func _sline(x0: int, y0: int, x1: int, y1: int, vo: int, c: Color) -> void:
		var dx := absi(x1 - x0)
		var dy := -absi(y1 - y0)
		var sx := 1 if x0 < x1 else -1
		var sy := 1 if y0 < y1 else -1
		var err := dx + dy
		while true:
			_sp(x0, y0, vo, c)
			if x0 == x1 and y0 == y1:
				break
			var e2 := 2 * err
			if e2 >= dy:
				err += dy; x0 += sx
			if e2 <= dx:
				err += dx; y0 += sy
