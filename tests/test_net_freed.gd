extends RefCounted
## Lane net-left: a multiplayer world that is over is freed, on the host and on every friend's PC. One that is not
## stays in memory until the game closes (one more per join: every join re-loads the world on every PC).

const Rig = preload("res://tests/net_rig.gd")
const Walk = preload("res://tests/ref_walk.gd")

const SAM := "freed-sam-key-0123456789abcdef"
const BOB := "freed-bob-key-0123456789abcdef"

func _none_left(t, seen: Array, what: String) -> void:
	var left := Walk.alive(seen)
	for l in left.slice(0, 80):
		print("STILL HERE %s: %s" % [what, l])
	t.check(seen.size() > 10, "%s: the walk saw the world: %d objects" % [what, seen.size()])
	t.check(left.is_empty(), "%s: all of it is freed, still here: %d of %d" % [what, left.size(), seen.size()])

func test_net_freed_worlds(t) -> void:
	var r = Rig.new(t, "nfreed")
	if r.h == null:
		return
	var sam = r.join(SAM, "Sam")
	t.check(r.turns(20) and r.inside(sam), "Sam plays")
	var before := Walk.all(r.h.ls.sim, "host world") + Walk.all(sam.ls.sim, "sam world")
	var bob = r.join(BOB, "Bob")
	t.check(r.turns(40) and r.inside(sam) and r.inside(bob), "Bob joins, everyone plays on")
	_none_left(t, before, "the worlds from before Bob's join")
	var host := Walk.all(r.h, "host")
	var friend := Walk.all(bob, "bob")
	sam = null
	bob = null
	r.stop()
	_none_left(t, host, "the host's session")
	_none_left(t, friend, "Bob's session")
