extends RefCounted
## A world is left while the landing places of a planet are still searched on a worker (game/landing_search.gd): the worker
## must end early, for quitting waits for it and the next world's search stands in line behind it. Measured against the same
## search to its end, on the same machine.

const LandingSearch = preload("res://game/landing_search.gd")
const F = preload("res://tests/test_space_flights.gd")

## The search and a weak look at its worker's reader. (Its own function: what a call gives back is held until the function
## that called ends.)
func _start(box: Array, u, id: int) -> void:
	box.append(LandingSearch.new(u, id, 0))
	box.append(weakref(box[0]._reader))

func _gone(ref) -> bool:
	return ref.get_ref() == null

## Microseconds from letting go until the worker has ended (its running work holds the reader).
func _let_go(box: Array) -> int:
	var ref = box.pop_back()
	var t0 := Time.get_ticks_usec()
	box.clear()
	while not _gone(ref):
		OS.delay_msec(1)
	return Time.get_ticks_usec() - t0

func test_leaving_ends_the_search(t) -> void:
	var u = F._game()[0]
	var ids: Array = []
	for id in range(1, 400):
		if ids.size() < 4 and u.gal().has_body(id) and u.can_make(id):
			ids.append(id)
	t.check(ids.size() == 4, "setup: four planets to look at")
	var whole := 0
	var left := 0
	for id: int in ids:
		var t0 := Time.get_ticks_usec()
		var made: Dictionary = u.look_ahead(id).take()
		whole += Time.get_ticks_usec() - t0
		t.check(made.has("far") and made.far.size() == u.STARTS, "planet %d: the search to its end has its places" % id)
		var box: Array = []
		_start(box, u, id)
		OS.delay_msec(20)                              # the worker is under way
		t.check(box[0].waits() and not _gone(box[1]), "planet %d: setup: under way" % id)
		left += _let_go(box)
	print("  whole %.0f ms, left %.0f ms" % [whole / 1000.0, left / 1000.0])
	t.check(left < whole / 2, "the worker ends in less than half of the search (%.0f of %.0f ms)" % [left / 1000.0, whole / 1000.0])
