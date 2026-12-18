extends RefCounted
## navy-n13 haul stall fix (5n+1 rows): sim/industry.gd _haul_row refused any carry when the buffer had
## under 2 free and already held some input, so with carries of Defs.CARRY_MAX (5) a crafts row needing
## 5n+1 >= 11 of one input (the vehicle factory's STEEL 16 row) stuck one short forever. A carry that
## finishes the row's shortfall is now allowed; a buffer with no shortfall keeps the old refusal.
## Pure: a stand-in colony (stock, stock_reserved, cit_host, tech) and a stand-in building.

const Defs = preload("res://sim/defs.gd")
const Industry = preload("res://sim/industry.gd")
const R = Defs.Res

class FakeColony extends RefCounted:
	var stock: Array = Defs.zeros()
	var stock_reserved: Array = Defs.zeros()
	var cit_host = null
	var tech := {}

func _bld(cap: int) -> Dictionary:
	return {"id": 77, "kind": "vehicle_factory", "own": 0, "restock": cap, "inp": Defs.zeros(), "inp_inc": Defs.zeros()}

func _row_def(r: int, need: int) -> Dictionary:
	return {"crafts": [{"out": R.PARTS, "arms": false, "n": 1, "in": [[r, need]], "ticks": 60, "tech": ""}]}

## Runs think_crafts the way a worker does: a haul lands in the buffer, a craft task ends the run.
## Returns [crafted, inp at the end, hauls].
func _fill(need: int, cap: int, stock: int) -> Array:
	var c := FakeColony.new()
	c.stock[R.STEEL] = stock
	var b := _bld(cap)
	var d := _row_def(R.STEEL, need)
	var hauls := 0
	for i in 40:
		var a := {"task": {}, "wait": 0}
		Industry.think_crafts(c, a, b, d)
		var k := str(a.task.get("k", ""))
		if k == "craft":
			return [true, int(b.inp[R.STEEL]), hauls]
		if k != "haul":
			return [false, int(b.inp[R.STEEL]), hauls]
		var n := int(a.task.n)
		c.stock[R.STEEL] -= n
		c.stock_reserved[R.STEEL] -= n
		b.inp_inc[R.STEEL] -= n
		b.inp[R.STEEL] += n
		hauls += 1
	return [false, int(b.inp[R.STEEL]), hauls]

func test_n13_row_needing_16_fills_and_crafts(t) -> void:
	var got := _fill(16, Defs.SAWMILL_INPUT_CAP, 40)
	t.check(got[0], "the 16-steel row never crafted, stuck at %d after %d hauls" % [got[1], got[2]])
	t.check(got[1] == 16, "16-steel row holds %d" % got[1])
	t.check(got[2] == 4, "16 steel in 4 carries (5+5+5+1), took %d" % got[2])

func test_n13_row_needing_11_fills_and_crafts(t) -> void:
	var got := _fill(11, Defs.SAWMILL_INPUT_CAP, 40)
	t.check(got[0], "the 11-steel row never crafted, stuck at %d after %d hauls" % [got[1], got[2]])
	t.check(got[1] == 11, "11-steel row holds %d" % got[1])

func test_n13_other_needs_still_fill(t) -> void:
	for need in [1, 4, 5, 6, 10, 12, 15, 18, 21, 24]:
		var got := _fill(need, Defs.SAWMILL_INPUT_CAP, 60)
		t.check(got[0] and got[1] >= need, "need %d: crafted=%s inp=%d" % [need, got[0], got[1]])   # a full carry may overfill a small need (old behaviour)

func test_n13_last_carry_is_exactly_the_shortfall(t) -> void:
	var c := FakeColony.new()
	c.stock[R.STEEL] = 20
	var b := _bld(Defs.SAWMILL_INPUT_CAP)
	b.inp[R.STEEL] = 15
	var a := {"task": {}, "wait": 0}
	t.check(Industry._haul_row(c, a, b, R.STEEL, 16), "the last steel for a 16 row was refused")
	t.check(int(a.task.get("n", 0)) == 1, "carried %d, want 1" % int(a.task.get("n", 0)))
	t.check(c.stock_reserved[R.STEEL] == 1 and b.inp_inc[R.STEEL] == 1, "reserved/incoming not 1")

func test_n13_non_short_buffer_keeps_the_old_refusal(t) -> void:
	# Buffer cap 8 over a need of 4: 7 in, 1 free. No shortfall, so the 1-unit top-up stays refused.
	var c := FakeColony.new()
	c.stock[R.STEEL] = 20
	var b := _bld(8)
	b.inp[R.STEEL] = 7
	var a := {"task": {}, "wait": 0}
	t.check(not Industry._haul_row(c, a, b, R.STEEL, 4), "a 1-unit top-up of a full-enough buffer was allowed")
	t.check(a.task.is_empty() and c.stock_reserved[R.STEEL] == 0 and b.inp_inc[R.STEEL] == 0, "a refused haul left state behind")
	# An empty buffer still takes a normal carry.
	var b2 := _bld(8)
	var a2 := {"task": {}, "wait": 0}
	t.check(Industry._haul_row(c, a2, b2, R.STEEL, 4), "a normal carry was refused")
	t.check(int(a2.task.get("n", 0)) == 5, "normal carry %d, want 5" % int(a2.task.get("n", 0)))
