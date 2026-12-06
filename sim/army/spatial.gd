extends RefCounted
## Wrap-aware spatial hash (model 5.7): cells of 2^shift SUB, a GRID x GRID table addressed by (cell & mask).
## The world width in cells is a multiple of GRID (units: 20480 tiles / 8 = 2560 = 10 x 256; squads: 640 = 10 x 64),
## so the east-west seam stays adjacent; aliased far cells are filtered by the callers' distance checks.
## Doubly linked lists per cell (head / nxt / prv), O(1) insert and remove; an entity relinks only when it
## changes cell. Derived data: never saved, rebuilt from positions on load. Query order never decides
## anything (callers break ties by id).

var shift := 11            # cell size 2048 SUB = 8 tiles
var bits := 8
var mask := 255
var head := PackedInt32Array()
var nxt := PackedInt32Array()
var prv := PackedInt32Array()
var cel := PackedInt32Array()   # cell index of entity i, -1 = not linked
## A second, finer level (cells of half the size, same table size) for radius queries in dense crowds: the army's
## morale, target and suppression scans walk it with a disc test per cell. Kept in step by insert / remove / move.
## One chain per (faction, cell): fhead[(faction << fbits) | cell], so a scan walks only the factions it wants (the
## table grows by one faction's block on that faction's first insert). Its order never decides anything.
var fshift := 10
var fmask := 255
var fbits := 16
var fhead := PackedInt32Array()
var fnxt := PackedInt32Array()
var fprv := PackedInt32Array()
var fcel := PackedInt32Array()   # (faction << fbits) | fine cell of entity i, -1 = not linked
var ffb := PackedInt32Array()    # faction << fbits of entity i (set by insert)
var fcount := PackedInt32Array() # linked entities per faction
var fpres := 0                   # bit f: faction f has linked entities

func _init(cell_shift: int = 11, grid_bits: int = 8) -> void:
	shift = cell_shift
	bits = grid_bits
	mask = (1 << bits) - 1
	head.resize(1 << (bits * 2))
	head.fill(-1)
	fshift = cell_shift - 1
	fmask = mask
	fbits = bits * 2
	fhead.resize(1 << fbits)
	fhead.fill(-1)

func clear() -> void:
	head.fill(-1)
	cel.fill(-1)
	fhead.fill(-1)
	fcel.fill(-1)
	fcount.fill(0)
	fpres = 0

func ensure(count: int) -> void:
	if cel.size() >= count:
		return
	var old := cel.size()
	var c := maxi(64, old)
	while c < count:
		c *= 2
	nxt.resize(c)
	prv.resize(c)
	cel.resize(c)
	fnxt.resize(c)
	fprv.resize(c)
	fcel.resize(c)
	ffb.resize(c)
	for i in range(old, c):
		cel[i] = -1
		fcel[i] = -1

func cell_of(px: int, py: int) -> int:
	return (((py >> shift) & mask) << bits) | ((px >> shift) & mask)

func insert(i: int, px: int, py: int, fac: int = 0) -> void:
	var c := cell_of(px, py)
	var h := head[c]
	nxt[i] = h
	prv[i] = -1
	if h >= 0:
		prv[h] = i
	head[c] = i
	cel[i] = c
	var fb := fac << fbits
	while fhead.size() <= fb:
		var blk := PackedInt32Array()
		blk.resize(1 << fbits)
		blk.fill(-1)
		fhead.append_array(blk)
	if fcount.size() <= fac:
		fcount.resize(fac + 1)
	ffb[i] = fb
	_finsert(i, fb | (((py >> fshift) & fmask) << bits) | ((px >> fshift) & fmask))

func remove(i: int) -> void:
	_fremove(i)
	var c := cel[i]
	if c < 0:
		return
	var p := prv[i]
	var q := nxt[i]
	if p >= 0:
		nxt[p] = q
	else:
		head[c] = q
	if q >= 0:
		prv[q] = p
	cel[i] = -1

func _finsert(i: int, f: int) -> void:
	var h := fhead[f]
	fnxt[i] = h
	fprv[i] = -1
	if h >= 0:
		fprv[h] = i
	fhead[f] = i
	fcel[i] = f
	var g := f >> fbits
	fcount[g] += 1
	fpres |= 1 << g

func _fremove(i: int) -> void:
	var f := fcel[i]
	if f < 0:
		return
	var p := fprv[i]
	var q := fnxt[i]
	if p >= 0:
		fnxt[p] = q
	else:
		fhead[f] = q
	if q >= 0:
		fprv[q] = p
	fcel[i] = -1
	var g := f >> fbits
	fcount[g] -= 1
	if fcount[g] == 0:
		fpres &= ~(1 << g)

## Relink i if (px, py) is in another cell. Returns true when it moved cells (of the main level).
func move(i: int, px: int, py: int) -> bool:
	var f := ffb[i] | (((py >> fshift) & fmask) << bits) | ((px >> fshift) & fmask)
	var of := fcel[i]
	if f != of:
		# _fremove(i) then _finsert(i, f), inline (same links)
		if of >= 0:
			var p := fprv[i]
			var q := fnxt[i]
			if p >= 0:
				fnxt[p] = q
			else:
				fhead[of] = q
			if q >= 0:
				fprv[q] = p
		else:
			fcount[f >> fbits] += 1
			fpres |= 1 << (f >> fbits)
		var fh := fhead[f]
		fnxt[i] = fh
		fprv[i] = -1
		if fh >= 0:
			fprv[fh] = i
		fhead[f] = i
		fcel[i] = f
	var c := (((py >> shift) & mask) << bits) | ((px >> shift) & mask)     # cell_of(px, py)
	if c == cel[i]:
		return false
	remove_main(i)
	var h := head[c]
	nxt[i] = h
	prv[i] = -1
	if h >= 0:
		prv[h] = i
	head[c] = i
	cel[i] = c
	return true

func remove_main(i: int) -> void:
	var c := cel[i]
	if c < 0:
		return
	var p := prv[i]
	var q := nxt[i]
	if p >= 0:
		nxt[p] = q
	else:
		head[c] = q
	if q >= 0:
		prv[q] = p
	cel[i] = -1

## Entities in the (2r+1) x (2r+1) cells around (px, py), appended to out (cleared first).
## Reuses `out` (no allocation once it has grown). Callers filter by real distance.
func query(px: int, py: int, r: int, out: PackedInt32Array) -> int:
	var cx := px >> shift
	var cy := py >> shift
	var cnt := 0
	for oy in range(-r, r + 1):
		var row := ((cy + oy) & mask) << bits
		for ox in range(-r, r + 1):
			var i := head[row | ((cx + ox) & mask)]
			while i >= 0:
				if cnt >= out.size():
					out.resize(maxi(64, out.size() * 2))
				out[cnt] = i
				cnt += 1
				i = nxt[i]
	return cnt
