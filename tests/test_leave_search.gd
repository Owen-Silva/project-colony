extends RefCounted
## A world is left while the landing places of a planet are still searched on a worker (Universe.look_ahead): leaving waits
## for the worker, so the worker must end early. Measured against the same search to its end, on the same machine.

const F = preload("res://tests/test_space_flights.gd")

## How long letting go takes, right after the start. (Its own function: a value on the way out would hold the reader.)
func _let_go(u, id: int) -> int:
	var held: Array = [u.look_ahead(id)]
	OS.delay_msec(20)                              # the worker is under way
	var t0 := Time.get_ticks_usec()
	held.clear()
	return Time.get_ticks_usec() - t0

func test_leaving_does_not_wait_for_the_whole_search(t) -> void:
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
		left += _let_go(u, id)
	print("  whole %.0f ms, left %.0f ms" % [whole / 1000.0, left / 1000.0])
	t.check(left < whole / 2, "leaving waits less than half of the search (%.0f of %.0f ms)" % [left / 1000.0, whole / 1000.0])
