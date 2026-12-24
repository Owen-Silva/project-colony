extends RefCounted
## Lane net-left: a multiplayer world that is over is freed, on the host and on every friend's PC. One that is not
## stays in memory until the game closes (one more per join: every join re-loads the world on every PC).

const Rig = preload("res://tests/net_rig.gd")
const Walk = preload("res://tests/ref_walk.gd")
const PlayerId = preload("res://net/player_id.gd")
const WB = preload("res://tests/test_army_wire_b.gd")
const AD = preload("res://sim/army/army_defs.gd")

const SAM := "freed-sam-key-0123456789abcdef"
const BOB := "freed-bob-key-0123456789abcdef"

## `keep`: objects that outlive it by design, each of which must be in there.
func _none_left(t, seen: Array, what: String, keep := []) -> void:
	var due := seen.filter(func(e): return not keep.has(e[1].get_ref()))
	t.check(seen.size() - due.size() == keep.size(), "%s: %d kept by design, expected %d" % [what, seen.size() - due.size(), keep.size()])
	var left := Walk.alive(due)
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
	# The player key: PlayerId holds one object per key for the whole process (the next session takes the same one).
	_none_left(t, host, "the host's session", [PlayerId.labelled(Rig.HOST_KEY)])
	_none_left(t, friend, "Bob's session", [PlayerId.labelled(BOB)])

## Two colonies and one wall piece: the army and its defences then read one view over every player's walls.
func test_net_freed_walls(t) -> void:
	var w := WB._duo(t, WB.SEED_B)
	if w.is_empty():
		return
	var s = w[0]
	var c = s.players[1].colony
	var at := WB._free_run(s, c, 1)
	t.check(at.x >= 0, "a free tile")
	if at.x < 0:
		return
	t.check(c.walls.place(at.x, at.y, "stone_wall", AD.player_faction(1), 1) == "", "a wall piece")
	s._walls_view()
	for i in 30:
		s.step()
	t.check(s.defences.walls != null and s.defences.walls != c.walls, "the defences read a view over both players' walls")
	var seen := Walk.all(s, "sim")
	c = null
	s = null
	w.clear()
	_none_left(t, seen, "two players with a wall")
