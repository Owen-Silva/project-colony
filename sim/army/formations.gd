extends RefCounted
## Formation slots (stage 5, lane A2). Pure integer maths, no state but one lazily built lookup table, so it is
## lockstep-safe and allocation-free after the first call.
##
## A slot is an offset in SUB from the squad's order point (the centre of its front rank). Slot 0 is the
## centre front (the leader's), then the rest of the front rank centre-out (right before left), then the next
## rank back, and so on. Offsets are precomputed for every formation (ArmyDefs.Form), every squad size
## 1..ArmyDefs.SQUAD_MAX and every facing (Los.dir8: 0 = +x, 1 = +x+y, 2 = +y, ... 7 = +x-y), rotated by an
## integer table (diagonals use 181/256 for 1/sqrt 2), so no float is ever touched.
##
## Spacing comes from ArmyDefs.FORMS[form].spacing (tiles). Rank widths: line 6, column 2, tight ceil(sqrt n),
## loose 6. The formation EFFECTS (speed, hit, cohesion) stay in ArmyDefs.FORMS and are applied by A1.
##
## Slot assignment (assign): leader first to slot 0, then by role (melee front, ranged behind, medic last),
## then each unit takes the nearest free slot of its role band, ties to the lower unit id, then the lower slot.

const Defs = preload("res://sim/defs.gd")
const AD = preload("res://sim/army/army_defs.gd")

const SUB := AD.SUB
const NMAX := AD.SQUAD_MAX
const FACINGS := 8
## Facing unit vectors x 256, index = Los.dir8.
const DIR_X := [256, 181, 0, -181, -256, -181, 0, 181]
const DIR_Y := [0, 181, 256, 181, 0, -181, -256, -181]
## Rank width per formation (TIGHT computes ceil(sqrt n) instead: -1).
const WIDTH := [6, 2, -1, 6]
## Role bands for assign(): melee front, ranged behind, medic last.
enum Role { MELEE, RANGED, MEDIC }

## Table layout: for (form, facing, n): base index = _base[(form * FACINGS + facing) * (NMAX + 1) + n]; then
## 2n ints (dx, dy) per slot in slot order.
static var _t := PackedInt32Array()
static var _base := PackedInt32Array()

static func _ensure() -> void:
	if not _t.is_empty():
		return
	var nf: int = AD.FORMS.size()
	_base.resize(nf * FACINGS * (NMAX + 1))
	_base.fill(-1)
	var f_loc := PackedInt32Array()
	var s_loc := PackedInt32Array()
	for form in nf:
		for n in range(1, NMAX + 1):
			_local(form, n, f_loc, s_loc)
			for fc in FACINGS:
				_base[(form * FACINGS + fc) * (NMAX + 1) + n] = _t.size()
				var fx: int = DIR_X[fc]
				var fy: int = DIR_Y[fc]
				# side vector = facing turned +90 degrees (x right, y down): (-fy, fx)
				for i in n:
					var a: int = f_loc[i]
					var b: int = s_loc[i]
					_t.append((a * fx - b * fy + 128) >> 8)
					_t.append((a * fy + b * fx + 128) >> 8)

## Local (forward, side) offsets of n slots for `form`, in slot order, SUB.
static func _local(form: int, n: int, f_loc: PackedInt32Array, s_loc: PackedInt32Array) -> void:
	f_loc.resize(n)
	s_loc.resize(n)
	var sp: int = int(AD.FORMS[form].spacing) * SUB
	var w: int = width(form, n)
	var i := 0
	var rank := 0
	while i < n:
		var rw := mini(w, n - i)
		# centre-out order: k = 0, 1, -1, 2, -2 ... over half-steps (2j - (rw - 1)) * sp / 2
		var order := []     # table build only (once): Array, since PackedInt32Array has no sort_custom
		for j in rw:
			order.append(j)
		order.sort_custom(func(p, q): return _centre_before(p, q, rw))
		for j in order:
			f_loc[i] = -rank * sp
			s_loc[i] = (2 * j - (rw - 1)) * sp / 2
			i += 1
		rank += 1

static func _centre_before(p: int, q: int, rw: int) -> bool:
	var dp := absi(2 * p - (rw - 1))
	var dq := absi(2 * q - (rw - 1))
	if dp != dq:
		return dp < dq
	return p > q     # equal distance: the right-hand side (higher side offset) first

## Rank width of `form` for n men.
static func width(form: int, n: int) -> int:
	var w: int = WIDTH[clampi(form, 0, WIDTH.size() - 1)]
	if w > 0:
		return w
	var r := 1
	while r * r < n:
		r += 1
	return r

## Index of slot 0 of (form, n, facing) in table(); slot i is table()[b + 2i], table()[b + 2i + 1].
static func base(form: int, n: int, facing: int) -> int:
	_ensure()
	return _base[(clampi(form, 0, AD.FORMS.size() - 1) * FACINGS + posmod(facing, FACINGS)) * (NMAX + 1) + clampi(n, 1, NMAX)]

static func table() -> PackedInt32Array:
	_ensure()
	return _t

## Slot i of (form, n, facing) as a SUB offset (Vector2i is a value: no allocation).
static func slot(form: int, n: int, facing: int, i: int) -> Vector2i:
	var b := base(form, n, facing) + 2 * clampi(i, 0, clampi(n, 1, NMAX) - 1)
	return Vector2i(_t[b], _t[b + 1])

## The facing a formation dragged from (x, y) to (x2, y2) gets: the drag line's normal, the drag turned -90
## degrees (Total War style: dragging left to right faces up the screen, -y; right to left faces down).
static func drag_facing(x: int, y: int, x2: int, y2: int) -> int:
	var dx := x2 - x
	var dy := y2 - y
	if dx == 0 and dy == 0:
		return 6
	return _dir8(dy, -dx)

## The facing toward (dx, dy) (same buckets as Los.dir8; duplicated so formations.gd has no Los dependency).
static func facing_to(dx: int, dy: int) -> int:
	return _dir8(dx, dy)

static func _dir8(dx: int, dy: int) -> int:
	var ax := absi(dx)
	var ay := absi(dy)
	if ax * 5 > ay * 12:
		return 0 if dx >= 0 else 4
	if ay * 5 > ax * 12:
		return 2 if dy >= 0 else 6
	if dx >= 0:
		return 1 if dy >= 0 else 7
	return 3 if dy >= 0 else 5

## Assign squad members to slots. `ids` = unit ids ascending (Squads.members), `roles` = Role per member (same
## order), `px`/`py` = their current SUB positions relative to the order point, `lead` = index in ids of the
## leader (-1 none). Writes the slot of member k into out[k] (out resized to n once; reuse it across calls).
## O(n^2) with n <= 12; no allocation when out already has size n.
static func assign(form: int, facing: int, ids: PackedInt32Array, roles: PackedInt32Array, px: PackedInt32Array,
		py: PackedInt32Array, lead: int, out: PackedInt32Array) -> void:
	var n := mini(ids.size(), NMAX)
	if out.size() != ids.size():
		out.resize(ids.size())
	out.fill(-1)
	if n == 0:
		return
	var b := base(form, n, facing)
	var taken := 0     # bitmask of slots in use (n <= 12)
	if lead >= 0 and lead < n:
		out[lead] = 0
		taken = 1
	# role bands in slot order: melee first, then ranged, then medics (the leader's slot counts for its role)
	var c0 := 0
	var c1 := 0
	for k in n:
		var r := clampi(roles[k], 0, 2)
		if r == 0:
			c0 += 1
		elif r == 1:
			c1 += 1
	for role in 3:
		var lo := 0 if role == 0 else (c0 if role == 1 else c0 + c1)
		var hi := c0 if role == 0 else (c0 + c1 if role == 1 else n)
		for k in n:     # ids ascending, so ties go to the lower id
			if out[k] >= 0 or clampi(roles[k], 0, 2) != role:
				continue
			var best := _nearest(b, lo, hi, taken, px[k], py[k])
			if best < 0:      # own band full (the leader took a slot in it): any free slot
				best = _nearest(b, 0, n, taken, px[k], py[k])
			out[k] = best
			taken |= 1 << best
	for k in range(n, ids.size()):
		out[k] = -1

## The free slot in [lo, hi) nearest to (x, y), ties to the lower slot; -1 if none is free.
static func _nearest(b: int, lo: int, hi: int, taken: int, x: int, y: int) -> int:
	var best := -1
	var best_d := 0
	for s in range(lo, hi):
		if (taken >> s) & 1:
			continue
		var dx: int = _t[b + 2 * s] - x
		var dy: int = _t[b + 2 * s + 1] - y
		var d := dx * dx + dy * dy
		if best < 0 or d < best_d:
			best = s
			best_d = d
	return best
