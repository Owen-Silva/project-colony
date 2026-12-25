extends RefCounted
## The good places of a planet, found while the window that shows them (ui/landing_picker.gd) is open already: the same
## places in the same order as Universe.good_spots(), one step() a frame. A planet nobody is awake on is made by a
## worker thread first. Only looks: no planet of the game is changed.

var to := 0
var spots: Array = []                # found so far, best first
var world = null                     # the planet's ground, null = not made yet
var done := false

var _uni
var _pid := 0
var _reader = null                   # the worker
var _next := 0                       # the start whose place comes next

func _init(uni, p_to: int, pid: int) -> void:
	_uni = uni
	to = p_to
	_pid = pid
	_reader = uni.look_ahead(to)

## Another world, or back at the title (game/space_ui.gd reset(): nothing else drops a search whose worker is busy): the worker
## ends at its next look at the flag instead of searching on for nobody. The reader cannot see this by itself: its running
## work holds it.
func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE and _reader != null:
		_reader.stop.on = true
		_reader.take()                   # nobody reads what it gives

## The worker is still busy: nothing has been found, and nothing here can be out of date.
func waits() -> bool:
	return _reader != null

func step() -> void:
	if done:
		return
	if _reader != null:
		if _reader.done():
			_uni.look_take(to, _reader)
			_reader = null
		return
	var s = _uni._look(to)
	if s == null:
		done = true
		return
	var p = s.player(_pid)
	if p != null and p.colony != null:
		spots = _uni.near_spots(s, _pid)
		done = true
	elif world != null:                  # (the frame before has shown the ground)
		_uni.add_spot(s, p, _uni.far_spot(to, s.world, _next), spots)
		_next += 1
		done = _next >= _uni.STARTS
	world = s.world
