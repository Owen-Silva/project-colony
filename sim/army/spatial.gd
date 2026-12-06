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

func _init(cell_shift: int = 11, grid_bits: int = 8) -> void:
	shift = cell_shift
	bits = grid_bits
	mask = (1 << bits) - 1
	head.resize(1 << (bits * 2))
	head.fill(-1)

func clear() -> void:
	head.fill(-1)
	cel.fill(-1)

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
	for i in range(old, c):
		cel[i] = -1

func cell_of(px: int, py: int) -> int:
	return (((py >> shift) & mask) << bits) | ((px >> shift) & mask)

func insert(i: int, px: int, py: int) -> void:
	var c := cell_of(px, py)
	var h := head[c]
	nxt[i] = h
	prv[i] = -1
	if h >= 0:
		prv[h] = i
	head[c] = i
	cel[i] = c

func remove(i: int) -> void:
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

## Relink i if (px, py) is in another cell. Returns true when it moved cells.
func move(i: int, px: int, py: int) -> bool:
	var c := cell_of(px, py)
	if c == cel[i]:
		return false
	remove(i)
	insert(i, px, py)
	return true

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
