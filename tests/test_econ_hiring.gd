extends RefCounted
## Lane econ-levels: whole people are shared among employers by turns (labor._by_turns). With labour short a town hires
## one or two people a day; rounding by largest remainder gave them to the biggest employer every single day, so a farm
## of two posts beside a building site stood empty for weeks and the town ran out of food (soak seeds 5, 7, 11, 41).

const DE = preload("res://sim/econ/defs_econ.gd")
const Labor = preload("res://sim/econ/labor.gd")

## Hires of each employer over `days`, everybody at the market's pay, places as they stand each day.
static func _run(places: Array, per_day: int, days: int, from_day: int) -> Array:
	var got: Array = []
	got.resize(places.size())
	got.fill(0)
	for d in days:
		var wts := PackedInt64Array()
		var caps := PackedInt64Array()
		for p in places:
			wts.append(int(p) * 100 * 100)
			caps.append(int(p))
		var a: PackedInt64Array = Labor._alloc_capped(per_day, wts, caps, Labor.turn_bp(from_day + d))
		for i in a.size():
			got[i] += a[i]
	return got

func test_small_employers_get_their_share(t) -> void:
	# Four farms of 2 places among three sites of 24: 8 of 80 places, so a tenth of what is hired.
	for from_day in [0, 7, 10, 23, 41]:
		var got := _run([24, 2, 2, 24, 2, 2, 24], 2, 30, from_day)
		var farms: int = got[1] + got[2] + got[4] + got[5]
		t.check(farms >= 4 and farms <= 8, "from day %d: the farms' 8 of 80 places got %d of 60 hires, want about 6" % [from_day, farms])
		var sum := 0
		for g in got:
			sum += g
		t.check(sum == 60, "60 people hired, got %d" % sum)

func test_caps_and_zero_weights(t) -> void:
	for d in 40:
		var turn: int = Labor.turn_bp(d)
		t.check(turn >= 0 and turn < DE.BP, "the turn stays on the row")
		var a: PackedInt64Array = Labor._alloc_capped(9, PackedInt64Array([0, 50, 900, 3]), PackedInt64Array([5, 2, 4, 6]), turn)
		t.check(a[0] == 0, "a job that draws nobody got %d" % a[0])
		t.check(a[1] <= 2 and a[2] <= 4 and a[3] <= 6, "over its places: %s" % [a])
		t.check(a[1] + a[2] + a[3] == 9, "9 people for 12 places, placed %d" % (a[1] + a[2] + a[3]))
